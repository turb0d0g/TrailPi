//
//  CGFloat+SafeFrame.swift
//  SSHSwiftUIDemo
//

//
//  CGFloat+SafeFrame.swift
//  SSHSwiftUIDemo
//

import CoreGraphics

extension CGFloat {
    func safeFrameDimension(
        _ label: String,
        file: StaticString = #fileID,
        line: UInt = #line
    ) -> CGFloat {
        guard isFinite, self >= 0 else {
            print("""
            [SafeFrame][INVALID]
              label=\(label)
              value=\(self)
              file=\(file)
              line=\(line)
            """)

            return 0
        }

        return self
    }
}
