//
//  SolidNavBar.swift
//  SSHSwiftUIDemo
//
//  Solid grey toolbar overlay usable on top of full-screen content.
//  Now supports attributed titles for dynamic coloring (e.g., pulsing red dot).
//

import SwiftUI

public struct SolidNavBar: View {
    public struct Action {
        public var icon: String
        public var accessibilityLabel: String
        public var action: () -> Void
        public init(icon: String, accessibilityLabel: String, action: @escaping () -> Void) {
            self.icon = icon
            self.accessibilityLabel = accessibilityLabel
            self.action = action
        }
    }

    private let title: String?
    private let titleAttributed: AttributedString?
    private let subtitle: String?
    private let leading: Action?
    private let trailing: [Action]

    public init(
        title: String,
        subtitle: String? = nil,
        leading: Action? = nil,
        trailing: [Action] = []
    ) {
        self.title = title
        self.titleAttributed = nil
        self.subtitle = subtitle
        self.leading = leading
        self.trailing = trailing
    }

    public init(
        titleAttributed: AttributedString,
        subtitle: String? = nil,
        leading: Action? = nil,
        trailing: [Action] = []
    ) {
        self.title = nil
        self.titleAttributed = titleAttributed
        self.subtitle = subtitle
        self.leading = leading
        self.trailing = trailing
    }

    public var body: some View {
        HStack(spacing: 12) {
            if let leading {
                Button(action: leading.action) {
                    Image(systemName: leading.icon)
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel(leading.accessibilityLabel)
            }

            VStack(alignment: .leading, spacing: 1) {
                if let titleAttributed {
                    Text(titleAttributed)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                } else if let title {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12, weight: .regular, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(Array(trailing.enumerated()), id: \.offset) { _, item in
                Button(action: item.action) {
                    Image(systemName: item.icon)
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel(item.accessibilityLabel)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color(.systemGray5))
        .overlay(Divider(), alignment: .bottom)
    }
}
