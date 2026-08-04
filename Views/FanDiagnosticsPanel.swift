//
//  FanDiagnosticsPanel.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/2/26.
//


//
//  FanDiagnosticsPanel.swift
//  SSHSwiftUIDemo
//

import SwiftUI
import UIKit

public struct FanDiagnosticsPanel: View {
    let diagnostics: NoctuaFanDiagnostics?
    let throttledRaw: String
    let undervoltNow: Bool
    let undervoltHistory: Bool
    let lastError: String?
    let rawJSON: String

    init(
        diagnostics: NoctuaFanDiagnostics?,
        throttledRaw: String,
        undervoltNow: Bool,
        undervoltHistory: Bool,
        lastError: String?,
        rawJSON: String
    ) {
        self.diagnostics = diagnostics
        self.throttledRaw = throttledRaw
        self.undervoltNow = undervoltNow
        self.undervoltHistory = undervoltHistory
        self.lastError = lastError
        self.rawJSON = rawJSON
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                row("CGI User", diagnostics?.user ?? "—")
                row("vcgencmd", diagnostics?.vcgencmdPath ?? "missing")
                row("Throttled", throttledRaw)
                row("Undervolt Now", undervoltNow ? "YES" : "no")
                row("Undervolt History", undervoltHistory ? "YES" : "no")

                pathSection("PWM Chips", diagnostics?.pwmChips ?? [])
                pathSection("GPIO Chips", diagnostics?.gpioChips ?? [])
                //pathSection("Fan Inputs", diagnostics?.fanInputs ?? [])

                if let lastError, !lastError.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Last Error")
                            .font(.headline)

                        Text(lastError)
                            .font(.caption.monospaced())
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                }

                Button {
                    UIPasteboard.general.string = rawJSON
                } label: {
                    Label("Copy Raw JSON", systemImage: "doc.on.doc")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Text(rawJSON)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .padding()
                    .background(.thinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding()
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.secondary)

            Spacer()

            Text(value)
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
    }

    private func pathSection(_ title: String, _ values: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)

            if values.isEmpty {
                Text("none detected")
                    .font(.caption.monospaced())
                    .foregroundStyle(.orange)
            } else {
                ForEach(values, id: \.self) { value in
                    Text(value)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
    }
}
