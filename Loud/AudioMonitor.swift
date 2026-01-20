//
//  AudioMonitor.swift
//  Loud
//
//  Created by Razvan Popescu on 18/01/2026.
//

import AVFoundation
import Observation

@MainActor
@Observable
class AudioMonitor {
    var currentDecibels: Float = -80.0
    var isMonitoring: Bool = false
    var hasPermission: Bool = false
    
    private var audioEngine: AVAudioEngine?
    private var inputNode: AVAudioInputNode?
    var threshold: Float = -55.0 // Default threshold in decibels
    private var alarmCallback: (() -> Void)?
    private var alarmStopCallback: (() -> Void)?
    
    // Smoothing for decibel readings
    private var decibelHistory: [Float] = []
    private let historySize = 10
    
    // Calibration
    private var calibrationSamples: [Float] = []
    private var baselineLevel: Float = -80.0
    private let calibrationSampleCount = 30
    private var isCalibrating = true
    
    // Alarm state - prevent feedback loop
    private var isAlarmActive = false
    private var alarmCooldownUntil: Date?
    private var alarmStartedAt: Date?
    private var alarmStartLevel: Float = -80.0 // Sound level when alarm started
    private var monitoringCheckTask: Task<Void, Never>?
    
    init() {
        checkMicrophonePermission()
    }
    
    func checkMicrophonePermission() {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            hasPermission = true
        case .denied, .undetermined:
            hasPermission = false
        @unknown default:
            hasPermission = false
        }
    }
    
    func requestMicrophonePermission() async {
        let granted = await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        hasPermission = granted
    }
    
    
    func setAlarmCallback(_ callback: @escaping () -> Void) {
        alarmCallback = { [weak self] in
            // Only call callback if alarm is not already active
            guard let self = self, !self.isAlarmActive else { return }
            callback()
        }
    }
    
    func setAlarmStopCallback(_ callback: @escaping () -> Void) {
        alarmStopCallback = callback
    }
    
    func setAlarmActive(_ active: Bool) {
        if active && !isAlarmActive {
            // Only start if not already active
            isAlarmActive = true
            alarmStartedAt = Date()
            
            // Pause monitoring to prevent feedback loop
            // The audio engine will keep running but we'll stop processing buffers
            inputNode?.removeTap(onBus: 0)
            
            // Automatically stop alarm after 3 seconds
            monitoringCheckTask = Task { @MainActor in
                // Wait for 3 seconds
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                
                // Stop alarm automatically after 3 seconds
                if isAlarmActive {
                    setAlarmActive(false)
                    alarmStopCallback?()
                }
            }
        } else if !active && isAlarmActive {
            // Only stop if currently active
            isAlarmActive = false
            // Cancel the auto-stop task
            monitoringCheckTask?.cancel()
            monitoringCheckTask = nil
            
            // When alarm stops, add a cooldown period before checking threshold again
            alarmCooldownUntil = Date().addingTimeInterval(2.0) // 2 second cooldown
            alarmStartedAt = nil
            alarmStartLevel = -80.0
            
            // Resume monitoring after a brief delay to let alarm sound fade
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 500_000_000) // 0.5 second delay
                if isMonitoring && !isAlarmActive {
                    resumeMonitoring()
                }
            }
        }
    }
    
    private func resumeMonitoring() {
        guard let inputNode = inputNode, let audioEngine = audioEngine, audioEngine.isRunning else {
            return
        }
        
        // Clear history to get fresh readings when resuming
        decibelHistory.removeAll()
        
        // Temporarily disable smoothing during check - we want immediate readings
        // Reinstall the tap to resume monitoring
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.processAudioBuffer(buffer)
        }
    }
    
    func startMonitoring() {
        guard hasPermission else {
            Task {
                await requestMicrophonePermission()
                if hasPermission {
                    startMonitoring()
                }
            }
            return
        }
        
        guard !isMonitoring else { return }
        
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers])
            try audioSession.setActive(true)
            
            audioEngine = AVAudioEngine()
            guard let audioEngine = audioEngine else { return }
            
            inputNode = audioEngine.inputNode
            guard let inputNode = inputNode else { return }
            
            let recordingFormat = inputNode.outputFormat(forBus: 0)
            
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
                self?.processAudioBuffer(buffer)
            }
            
            try audioEngine.start()
            isMonitoring = true
            
        } catch {
            print("Failed to start audio monitoring: \(error.localizedDescription)")
        }
    }
    
    func stopMonitoring() {
        guard isMonitoring else { return }
        
        // Cancel any monitoring check task
        monitoringCheckTask?.cancel()
        monitoringCheckTask = nil
        
        inputNode?.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        inputNode = nil
        
        do {
            try AVAudioSession.sharedInstance().setActive(false)
        } catch {
            print("Failed to deactivate audio session: \(error.localizedDescription)")
        }
        
        isMonitoring = false
        currentDecibels = -80.0
        decibelHistory.removeAll()
        calibrationSamples.removeAll()
        baselineLevel = -80.0
        isCalibrating = true
    }
    
    private func processAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData else { return }
        guard buffer.frameLength > 0 else { return }
        
        let channelDataValue = channelData.pointee
        let channelDataValueArray = stride(from: 0, to: Int(buffer.frameLength), by: buffer.stride)
            .map { channelDataValue[$0] }
        
        // Calculate RMS (Root Mean Square)
        let sumOfSquares = channelDataValueArray.map { $0 * $0 }.reduce(0, +)
        let meanSquare = sumOfSquares / Float(buffer.frameLength)
        let rms = sqrt(meanSquare)
        
        // Avoid log10(0) by using a very small epsilon
        let minRMS: Float = 1e-6
        let safeRMS = max(rms, minRMS)
        
        // Convert to decibels: dB = 20 * log10(amplitude)
        // For normalized audio (range -1.0 to 1.0), we need to scale appropriately
        let db = 20 * log10(safeRMS)
        
        // Normalize to a 0-80 range for display
        // Typical range: -80 dB (silence) to 0 dB (maximum)
        // We'll map this to our display range
        let normalizedDB = max(-80.0, min(0.0, db))
        
        Task { @MainActor in
            // Calibration phase: establish baseline
            if isCalibrating {
                calibrationSamples.append(normalizedDB)
                if calibrationSamples.count >= calibrationSampleCount {
                    // Calculate baseline as average of calibration samples
                    baselineLevel = calibrationSamples.reduce(0, +) / Float(calibrationSamples.count)
                    isCalibrating = false
                    calibrationSamples.removeAll()
                }
                // During calibration, show the reading but don't trigger alarms
                currentDecibels = normalizedDB
                return
            }
            
            // After calibration, use relative measurement
            // Calculate relative level above baseline
            let relativeDB = normalizedDB - baselineLevel
            
            // Add to history for smoothing
            decibelHistory.append(relativeDB)
            if decibelHistory.count > historySize {
                decibelHistory.removeFirst()
            }
            
            // Calculate smoothed average
            let smoothedDB = decibelHistory.reduce(0, +) / Float(decibelHistory.count)
            
            // Display as absolute value (baseline + relative)
            currentDecibels = baselineLevel + smoothedDB
            
            // Check if threshold is exceeded (use smoothed value to avoid false alarms)
            let isInCooldown = alarmCooldownUntil != nil && Date() < alarmCooldownUntil!
            let currentLevel = baselineLevel + smoothedDB
            
            // Only check for new alarms if not currently active and not in cooldown
            // Note: Monitoring is paused while alarm is active, so we won't get here during alarm
            if !isAlarmActive && !isInCooldown && currentLevel > threshold {
                // Sound level exceeded threshold - trigger alarm
                // The callback will set isAlarmActive to true and pause monitoring
                alarmCallback?()
            }
            
            // Clear cooldown if it has expired
            if let cooldownUntil = alarmCooldownUntil, Date() >= cooldownUntil {
                alarmCooldownUntil = nil
            }
        }
    }
    
    deinit {
        // Use MainActor.assumeIsolated to access main actor properties in deinit
        MainActor.assumeIsolated {
            if isMonitoring {
                inputNode?.removeTap(onBus: 0)
                audioEngine?.stop()
                audioEngine = nil
                inputNode = nil
                
                do {
                    try AVAudioSession.sharedInstance().setActive(false)
                } catch {
                    // Silently fail in deinit
                }
            }
        }
    }
}
