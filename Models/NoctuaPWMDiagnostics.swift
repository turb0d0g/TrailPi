//
//  NoctuaPWMDiagnostics.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/8/26.
//


//
//  NoctuaPWMDiagnostics.swift
//  SSHSwiftUIDemo
//

import Foundation

struct NoctuaPWMDiagnostics: Decodable, Equatable {
    let ok: Bool?
    let mode: String?
    let duty: Int?
    let dutyPercent: Int?
    let manualDuty: Int?
    let pwmGPIO: Int?
    let helper: String?
    let helperExists: Bool?
    let modeFile: String?
    let dutyFile: String?
    let error: String?
    let errors: [String]?

    enum CodingKeys: String, CodingKey {
        case ok
        case mode
        case duty
        case dutyPercent
        case manualDuty
        case pwmGPIO
        case helper
        case helperExists
        case modeFile
        case dutyFile
        case error
        case errors
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)

        self.ok = c.decodeLossyBoolIfPresent(CodingKeys.ok)
        self.mode = c.decodeLossyStringIfPresent(CodingKeys.mode)
        self.duty = c.decodeLossyIntIfPresent(CodingKeys.duty)
        self.dutyPercent = c.decodeLossyIntIfPresent(CodingKeys.dutyPercent)
        self.manualDuty = c.decodeLossyIntIfPresent(CodingKeys.manualDuty)
        self.pwmGPIO = c.decodeLossyIntIfPresent(CodingKeys.pwmGPIO)
        self.helper = c.decodeLossyStringIfPresent(CodingKeys.helper)
        self.helperExists = c.decodeLossyBoolIfPresent(CodingKeys.helperExists)
        self.modeFile = c.decodeLossyStringIfPresent(CodingKeys.modeFile)
        self.dutyFile = c.decodeLossyStringIfPresent(CodingKeys.dutyFile)
        self.error = c.decodeLossyStringIfPresent(CodingKeys.error)

        if let errorsArray = try? c.decodeIfPresent([String].self, forKey: CodingKeys.errors) {
            self.errors = errorsArray
        } else if let singleError = c.decodeLossyStringIfPresent(CodingKeys.errors) {
            self.errors = [singleError]
        } else {
            self.errors = nil
        }

        print("""
        [NoctuaPWMDiagnostics] decoded \
        ok=\(ok.map(String.init) ?? "nil") \
        mode=\(mode ?? "nil") \
        duty=\(duty.map(String.init) ?? "nil") \
        dutyPercent=\(dutyPercent.map(String.init) ?? "nil") \
        manualDuty=\(manualDuty.map(String.init) ?? "nil") \
        pwmGPIO=\(pwmGPIO.map(String.init) ?? "nil") \
        helperExists=\(helperExists.map(String.init) ?? "nil") \
        error=\(error ?? "nil")
        """)
    }
}