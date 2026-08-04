//
//  DotStatus.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/29/25.
//

import SwiftUI

// Views/Components/StatusDot.swift
struct StatusDot: View {
    let status: DotStatus
    var size: CGFloat = 12

    var body: some View {
        Circle()
            .fill(status.color)
            .frame(width: size, height: size)
    }
}
