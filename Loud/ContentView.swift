//
//  ContentView.swift
//  Loud
//
//  Created by Razvan Popescu on 18/01/2026.
//

import SwiftUI

struct ContentView: View {
    @State private var audioMonitor = AudioMonitor()
    @State private var alarmPlayer = AlarmPlayer()
    @State private var isAlarmActive = false
    
    var body: some View {
        VStack(spacing: 30) {
            // Title
            Text("Loud")
                .font(.largeTitle)
                .fontWeight(.bold)
                .padding(.top)
            
            // Sound level display
            VStack(spacing: 15) {
                Text("Current Sound Level")
                    .font(.headline)
                    .foregroundColor(.secondary)
                
                ZStack {
                    Circle()
                        .stroke(
                            Color.gray.opacity(0.3),
                            lineWidth: 20
                        )
                        .frame(width: 200, height: 200)
                    
                    Circle()
                        .trim(from: 0, to: CGFloat((audioMonitor.currentDecibels + 80) / 80))
                        .stroke(
                            levelColor,
                            style: StrokeStyle(lineWidth: 20, lineCap: .round)
                        )
                        .frame(width: 200, height: 200)
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.1), value: audioMonitor.currentDecibels)
                    
                    VStack {
                        Text("\(Int(audioMonitor.currentDecibels + 80))")
                            .font(.system(size: 48, weight: .bold))
                        Text("dB")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                
                if isAlarmActive {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.red)
                        Text("ALARM: Sound level exceeded!")
                            .font(.headline)
                            .foregroundColor(.red)
                    }
                    .padding()
                    .background(Color.red.opacity(0.1))
                    .cornerRadius(10)
                }
            }
            
            // Threshold control
            VStack(spacing: 10) {
                Text("Threshold: \(Int(audioMonitor.threshold)) dB")
                    .font(.headline)
                
                Slider(value: Binding(
                    get: { Double(audioMonitor.threshold) },
                    set: { audioMonitor.threshold = Float($0) }
                ), in: -80...0, step: 5) {
                    Text("Threshold")
                } minimumValueLabel: {
                    Text("-80")
                        .font(.caption)
                } maximumValueLabel: {
                    Text("0")
                        .font(.caption)
                }
            }
            .padding(.horizontal)
            
            // Control buttons
            VStack(spacing: 15) {
                if !audioMonitor.hasPermission {
                    Button(action: {
                        Task {
                            await audioMonitor.requestMicrophonePermission()
                        }
                    }) {
                        Label("Grant Microphone Permission", systemImage: "mic.fill")
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(10)
                    }
                } else {
                    Button(action: {
                        if audioMonitor.isMonitoring {
                            audioMonitor.stopMonitoring()
                            alarmPlayer.stopAlarm()
                            isAlarmActive = false
                            audioMonitor.setAlarmActive(false)
                        } else {
                            // Set callbacks before starting monitoring
                            audioMonitor.setAlarmCallback {
                                // Double-check to prevent multiple starts
                                if !isAlarmActive {
                                    isAlarmActive = true
                                    audioMonitor.setAlarmActive(true)
                                    alarmPlayer.playAlarm()
                                }
                            }
                            audioMonitor.setAlarmStopCallback {
                                // Double-check to prevent multiple stops
                                if isAlarmActive {
                                    isAlarmActive = false
                                    audioMonitor.setAlarmActive(false)
                                    alarmPlayer.stopAlarm()
                                }
                            }
                            audioMonitor.startMonitoring()
                        }
                    }) {
                        Label(
                            audioMonitor.isMonitoring ? "Stop Monitoring" : "Start Monitoring",
                            systemImage: audioMonitor.isMonitoring ? "stop.circle.fill" : "play.circle.fill"
                        )
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(audioMonitor.isMonitoring ? Color.red : Color.green)
                        .foregroundColor(.white)
                        .cornerRadius(10)
                    }
                    
                    if isAlarmActive {
                        Button(action: {
                            alarmPlayer.stopAlarm()
                            isAlarmActive = false
                            audioMonitor.setAlarmActive(false)
                            // After stopping alarm, check if we should resume monitoring
                            // The AudioMonitor will handle resuming after cooldown
                        }) {
                            Label("Stop Alarm", systemImage: "stop.fill")
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color.orange)
                                .foregroundColor(.white)
                                .cornerRadius(10)
                        }
                    }
                }
            }
            .padding(.horizontal)
            
            Spacer()
        }
        .padding()
        .onAppear {
            audioMonitor.setAlarmCallback {
                if !isAlarmActive {
                    isAlarmActive = true
                    audioMonitor.setAlarmActive(true)
                    alarmPlayer.playAlarm()
                }
            }
            audioMonitor.setAlarmStopCallback {
                if isAlarmActive {
                    isAlarmActive = false
                    audioMonitor.setAlarmActive(false)
                    alarmPlayer.stopAlarm()
                }
            }
        }
    }
    
    private var levelColor: Color {
        let level = audioMonitor.currentDecibels + 80
        let thresholdFloat = audioMonitor.threshold + 80
        if level > thresholdFloat {
            return .red
        } else if level > thresholdFloat * 0.7 {
            return .orange
        } else {
            return .green
        }
    }
}

#Preview {
    ContentView()
}
