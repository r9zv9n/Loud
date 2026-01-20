//
//  AlarmPlayer.swift
//  Loud
//
//  Created by Razvan Popescu on 18/01/2026.
//

import AVFoundation
import Foundation

class AlarmPlayer {
    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var isPlaying: Bool = false
    
    func playAlarm() {
        guard !isPlaying else { return }
        
        isPlaying = true
        
        // Create audio engine for playback
        let engine = AVAudioEngine()
        let playerNode = AVAudioPlayerNode()
        
        engine.attach(playerNode)
        
        // Get the output format from the main mixer node
        let outputFormat = engine.mainMixerNode.outputFormat(forBus: 0)
        engine.connect(playerNode, to: engine.mainMixerNode, format: outputFormat)
        
        do {
            // Set volume to maximum on the mixer node
            engine.mainMixerNode.volume = 1.0
            // Also set output volume to maximum
            engine.mainMixerNode.outputVolume = 1.0
            
            try engine.start()
            playerNode.play()
            
            self.audioEngine = engine
            self.playerNode = playerNode
            
            // Start playing beeps in a loop
            playBeep(using: outputFormat)
            
        } catch {
            print("Failed to start alarm engine: \(error.localizedDescription)")
            isPlaying = false
        }
    }
    
    private func playBeep(using format: AVAudioFormat) {
        guard isPlaying, let playerNode = playerNode else { return }
        
        // Generate a beep - at least 3 seconds long
        // Use a higher frequency (1200 Hz) for more piercing/noticeable sound
        let duration = 3.0
        let frequency = 1200.0
        let sampleRate = format.sampleRate
        
        let numberOfSamples = Int(sampleRate * duration)
        
        guard let audioBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(numberOfSamples)) else {
            return
        }
        
        audioBuffer.frameLength = AVAudioFrameCount(numberOfSamples)
        
        // Fill all channels with the same beep signal
        let channelCount = Int(format.channelCount)
        for channel in 0..<channelCount {
            guard let channelData = audioBuffer.floatChannelData?[channel] else {
                continue
            }
            
            // Generate beep with fade
            for i in 0..<numberOfSamples {
                let t = Double(i) / sampleRate
                let sample = sin(2.0 * Double.pi * frequency * t)
                // Fade in/out - but keep it minimal to maximize volume
                let fadeIn = min(1.0, Double(i) / (sampleRate * 0.02))
                let fadeOut = min(1.0, Double(numberOfSamples - i) / (sampleRate * 0.02))
                let envelope = fadeIn * fadeOut
                // Use maximum amplitude (1.0) - this is the loudest possible
                // Note: Values above 1.0 will cause clipping/distortion
                channelData[i] = Float(sample * envelope * 1.0)
            }
        }
        
        // Schedule the buffer
        playerNode.scheduleBuffer(audioBuffer) { [weak self] in
            // When buffer finishes, schedule next beep if still playing (no pause for continuous alarm)
            DispatchQueue.main.async {
                self?.playBeep(using: format)
            }
        }
    }
    
    func stopAlarm() {
        isPlaying = false
        playerNode?.stop()
        audioEngine?.stop()
        playerNode = nil
        audioEngine = nil
    }
}
