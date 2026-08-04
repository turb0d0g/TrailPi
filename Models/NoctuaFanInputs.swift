//
//  NoctuaFanInputs.swift
//  SSHSwiftUIDemo
//

import Foundation

struct NoctuaFanInputs: Decodable, Equatable {
    let pwmGPIO: Int?
    let tachGPIO: Int?
    let pulsesPerRev: Int?
    let pullup: String?
    let fanModel: String?

    enum CodingKeys: String, CodingKey {
        case pwmGPIO
        case tachGPIO
        case pulsesPerRev
        case pullup
        case fanModel
    }

    init(
        pwmGPIO: Int?,
        tachGPIO: Int?,
        pulsesPerRev: Int?,
        pullup: String?,
        fanModel: String?
    ) {
        self.pwmGPIO = pwmGPIO
        self.tachGPIO = tachGPIO
        self.pulsesPerRev = pulsesPerRev
        self.pullup = pullup
        self.fanModel = fanModel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)

        self.pwmGPIO = c.decodeLossyIntIfPresent(.pwmGPIO)
        self.tachGPIO = c.decodeLossyIntIfPresent(.tachGPIO)
        self.pulsesPerRev = c.decodeLossyIntIfPresent(.pulsesPerRev)
        self.pullup = c.decodeLossyStringIfPresent(.pullup)
        self.fanModel = c.decodeLossyStringIfPresent(.fanModel)
    }
}
