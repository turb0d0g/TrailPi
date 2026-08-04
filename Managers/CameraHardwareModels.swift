//
//  CameraPreset.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/31/26.
//


//
//  CameraHardwareModels.swift
//  SSHSwiftUIDemo
//
//  Models used exclusively by CameraHardwarePanel.
//  This file does not modify snapshot, recording, MP4 download, or HLS APIs.
//

import Foundation
/*
enum CameraPreset: String, Codable, CaseIterable, Sendable {
    case day
    case night

    var title: String {
        rawValue.capitalized
    }

    var toggled: Self {
        switch self {
        case .day:
            return .night

        case .night:
            return .day
        }
    }

    var systemImage: String {
        switch self {
        case .day:
            return "sun.max.fill"

        case .night:
            return "moon.stars.fill"
        }
    }
}

struct CameraHardwareDiagnostics: Decodable, Sendable {
    let presetFile: String
    let i2cDevice: String
    let i2cBusPresent: Bool
    let brightPiDetected: Bool
    let ledRegister: Int?
    let gain: Int?
    let infraredChannelsOn: [Int]
    let whiteChannelsOn: [Int]
    let timestamp: String
    let errors: [String]

    init(
        presetFile: String = "Unavailable",
        i2cDevice: String = "Unavailable",
        i2cBusPresent: Bool = false,
        brightPiDetected: Bool = false,
        ledRegister: Int? = nil,
        gain: Int? = nil,
        infraredChannelsOn: [Int] = [],
        whiteChannelsOn: [Int] = [],
        timestamp: String = "Unavailable",
        errors: [String] = []
    ) {
        self.presetFile = presetFile
        self.i2cDevice = i2cDevice
        self.i2cBusPresent = i2cBusPresent
        self.brightPiDetected = brightPiDetected
        self.ledRegister = ledRegister
        self.gain = gain
        self.infraredChannelsOn = infraredChannelsOn
        self.whiteChannelsOn = whiteChannelsOn
        self.timestamp = timestamp
        self.errors = errors
    }

    private enum CodingKeys: String, CodingKey {
        case presetFile
        case presetFileSnake = "preset_file"

        case i2cDevice
        case i2cDeviceSnake = "i2c_device"

        case i2cBusPresent
        case i2cBusPresentSnake = "i2c_bus_present"

        case brightPiDetected
        case brightPiDetectedSnake = "bright_pi_detected"

        case ledRegister
        case ledRegisterSnake = "led_register"

        case gain

        case infraredChannelsOn
        case infraredChannelsOnSnake = "infrared_channels_on"

        case whiteChannelsOn
        case whiteChannelsOnSnake = "white_channels_on"

        case timestamp
        case errors
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )

        presetFile =
            try container.decodeIfPresent(
                String.self,
                forKey: .presetFile
            )
            ?? container.decodeIfPresent(
                String.self,
                forKey: .presetFileSnake
            )
            ?? "Unavailable"

        i2cDevice =
            try container.decodeIfPresent(
                String.self,
                forKey: .i2cDevice
            )
            ?? container.decodeIfPresent(
                String.self,
                forKey: .i2cDeviceSnake
            )
            ?? "Unavailable"

        i2cBusPresent =
            try container.decodeIfPresent(
                Bool.self,
                forKey: .i2cBusPresent
            )
            ?? container.decodeIfPresent(
                Bool.self,
                forKey: .i2cBusPresentSnake
            )
            ?? false

        brightPiDetected =
            try container.decodeIfPresent(
                Bool.self,
                forKey: .brightPiDetected
            )
            ?? container.decodeIfPresent(
                Bool.self,
                forKey: .brightPiDetectedSnake
            )
            ?? false

        ledRegister =
            try container.decodeIfPresent(
                Int.self,
                forKey: .ledRegister
            )
            ?? container.decodeIfPresent(
                Int.self,
                forKey: .ledRegisterSnake
            )

        gain = try container.decodeIfPresent(
            Int.self,
            forKey: .gain
        )

        infraredChannelsOn =
            try container.decodeIfPresent(
                [Int].self,
                forKey: .infraredChannelsOn
            )
            ?? container.decodeIfPresent(
                [Int].self,
                forKey: .infraredChannelsOnSnake
            )
            ?? []

        whiteChannelsOn =
            try container.decodeIfPresent(
                [Int].self,
                forKey: .whiteChannelsOn
            )
            ?? container.decodeIfPresent(
                [Int].self,
                forKey: .whiteChannelsOnSnake
            )
            ?? []

        timestamp = try container.decodeIfPresent(
            String.self,
            forKey: .timestamp
        ) ?? "Unavailable"

        errors = try container.decodeIfPresent(
            [String].self,
            forKey: .errors
        ) ?? []
    }
}

struct CameraHardwareState: Decodable, Sendable {
    let preset: CameraPreset
    let brightPiIR: Bool
    let brightPiIntensity: Int
    let diagnostics: CameraHardwareDiagnostics?

    private enum CodingKeys: String, CodingKey {
        case preset

        case brightPiIR
        case brightPiIRSnake = "bright_pi_ir"

        case brightPiIntensity
        case brightPiIntensitySnake = "bright_pi_intensity"

        case diagnostics
    }

    init(
        preset: CameraPreset,
        brightPiIR: Bool,
        brightPiIntensity: Int,
        diagnostics: CameraHardwareDiagnostics?
    ) {
        self.preset = preset
        self.brightPiIR = brightPiIR
        self.brightPiIntensity = brightPiIntensity
        self.diagnostics = diagnostics
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )

        preset = try container.decodeIfPresent(
            CameraPreset.self,
            forKey: .preset
        ) ?? .day

        brightPiIR =
            try container.decodeIfPresent(
                Bool.self,
                forKey: .brightPiIR
            )
            ?? container.decodeIfPresent(
                Bool.self,
                forKey: .brightPiIRSnake
            )
            ?? false

        brightPiIntensity =
            try container.decodeIfPresent(
                Int.self,
                forKey: .brightPiIntensity
            )
            ?? container.decodeIfPresent(
                Int.self,
                forKey: .brightPiIntensitySnake
            )
            ?? 100

        diagnostics = try container.decodeIfPresent(
            CameraHardwareDiagnostics.self,
            forKey: .diagnostics
        )
    }
}

typealias CameraPresetResponse = CameraHardwareState
typealias CameraBrightPiResponse = CameraHardwareState
*/
