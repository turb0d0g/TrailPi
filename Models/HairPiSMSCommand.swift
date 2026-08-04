//
//  HairPiSMSCommand.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 8/2/26.
//


import Foundation

enum HairPiSMSCommand: String, CaseIterable, Identifiable {
    case wake = "WAKE"
    case status = "STATUS"
    case cameraOn = "CAMERA_ON"
    case cameraOff = "CAMERA_OFF"
    case snapshot = "SNAPSHOT"
    case recordStart = "RECORD_START"
    case recordStop = "RECORD_STOP"
    case shutdown = "SHUTDOWN"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wake: "Wake Pi"
        case .status: "Status"
        case .cameraOn: "Camera On"
        case .cameraOff: "Camera Off"
        case .snapshot: "Snapshot"
        case .recordStart: "Start Recording"
        case .recordStop: "Stop Recording"
        case .shutdown: "Shutdown"
        }
    }

    var systemImage: String {
        switch self {
        case .wake: "bolt.circle.fill"
        case .status: "waveform.path.ecg"
        case .cameraOn: "video.fill"
        case .cameraOff: "video.slash.fill"
        case .snapshot: "camera.fill"
        case .recordStart: "record.circle"
        case .recordStop: "stop.circle"
        case .shutdown: "power"
        }
    }

    var requiresHMAC: Bool {
        self == .wake || self == .shutdown
    }

    var manualText: String {
        rawValue.replacingOccurrences(of: "_", with: " ")
    }

    static var routineCommands: [Self] {
        allCases.filter { !$0.requiresHMAC }
    }

    static var privilegedCommands: [Self] {
        allCases.filter(\.requiresHMAC)
    }
}
