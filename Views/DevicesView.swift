//
//  DevicesView.swift
//  SSHSwiftUIDemo
//

//
//  DevicesView.swift
//  SSHSwiftUIDemo
//
/*
import SwiftUI
import OSLog

private let log = Logger(subsystem: "com.SSHSwiftUIDemo", category: "DevicesView")

struct DevicesView: View {
    @Environment(\.scenePhase) private var scenePhase

    // ✅ injected from SSHSwiftUIDemoApp
    @EnvironmentObject private var router: NavigationRouter
    @EnvironmentObject private var store: DeviceStore
    @EnvironmentObject private var vm: DevicesViewModel

    @State private var didRunInitialProbe = false

    // Scroll-reactive glass state
    @State private var scrollMinY: CGFloat = 0

    var body: some View {
        ZStack {
            GlassScreenBackground()

            Group {
                if vm.devices.isEmpty {
                    emptyState
                } else {
                    devicesList
                }
            }
        }
        .navigationTitle("Devices")
        .navigationBarTitleDisplayMode(.large)

        // Base glass on the actual navigation bar
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)

        // Scroll-reactive “thickening” glass layer
        .safeAreaInset(edge: .top, spacing: 0) {
            ScrollReactiveNavGlass(progress: navGlassProgress(from: scrollMinY))
        }

        .toolbar {
            ToolbarItem(placement: .topBarLeading) { EditButton() }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    router.goToAddDevice()
                } label: {
                    Image(systemName: "plus")
                }
            }
        }

        // --- Triggers ---------------------------------------------------------
        .task {
            guard !didRunInitialProbe else { return }
            didRunInitialProbe = true
            log.info("[DevicesView] Initial task -> requestRefresh(all)")
            vm.requestRefresh(.all, reason: "DevicesView.initialTask")
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            log.info("[DevicesView] scenePhase=.active -> requestRefresh(all)")
            vm.requestRefresh(.all, reason: "DevicesView.scenePhase.active")
        }
        .task(id: vm.devices.map(\.id)) {
            log.info("[DevicesView] devices changed -> requestRefresh(all)")
            vm.requestRefresh(.all, reason: "DevicesView.devicesChanged")
        }
    }

    private var devicesList: some View {
        List {
            // Offset probe sentinel (top of list)
            ScrollOffsetSentinel()

            ForEach(vm.devices) { device in
                row(device)
                    .id(device.id)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                    .listRowBackground(Color.clear)
            }
            .onDelete(perform: vm.delete)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .coordinateSpace(name: "devices.scroll")
        .onPreferenceChange(ScrollMinYKey.self) { newValue in
            scrollMinY = newValue
        }
        .refreshable {
            log.info("[DevicesView] Pull-to-refresh -> requestRefresh(all)")
            vm.requestRefresh(.all, reason: "DevicesView.pullToRefresh")
        }
    }

    // MARK: - Row
    @ViewBuilder
    private func row(_ d: Device) -> some View {
        let triple = vm.serviceStatuses[d.id] ?? ServiceTriple()

        LiquidGlassRow {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.name.isEmpty ? d.host : d.name)
                        .font(.headline)

                    Text("\(d.username)@\(d.host):\(d.port)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                LabeledTripleStatusDots(
                    ssh:  triple.ssh,
                    hls:  triple.hls,
                    http: triple.http,
                    size: 8,
                    spacing: 5
                )

                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .onTapGesture {
            // ✅ push using the ONE router instance bound to NavigationStack(path:)
            router.goToDeviceDetail(d)
        }
        .contextMenu {
            Button {
                vm.requestRefresh(.single(d), reason: "DevicesView.contextMenu.probeSingle")
            } label: {
                Label("Probe Now", systemImage: "dot.radiowaves.left.and.right")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                if let idx = vm.devices.firstIndex(of: d) {
                    vm.delete(at: IndexSet(integer: idx))
                }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(d.name.isEmpty ? d.host : d.name) status")
    }

    // MARK: - Empty state
    private var emptyState: some View {
        LiquidGlass {
            VStack(spacing: 16) {
                Image(systemName: "wifi.router")
                    .font(.system(size: 44, weight: .regular))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)

                Text("No Devices")
                    .font(.headline)

                Text("Tap the plus to add a device. I’ll probe it the second it lands here.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 24)

                Button {
                    router.goToAddDevice()
                } label: {
                    Label("Add Device", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
        }
    }

    // MARK: - Progress mapping
    private func navGlassProgress(from minY: CGFloat) -> CGFloat {
        let dy = max(0, -minY)
        let maxDy: CGFloat = 90
        return min(1, dy / maxDy)
    }
}

// MARK: - LiquidGlass row wrapper
private struct LiquidGlassRow<Content: View>: View {
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        LiquidGlass {
            content
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .shadow(radius: 10, y: 6)
    }
}

// MARK: - Background
private struct GlassScreenBackground: View {
    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()

            LinearGradient(
                colors: [
                    Color.primary.opacity(0.06),
                    Color.clear,
                    Color.primary.opacity(0.04)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Scroll offset plumbing
private enum ScrollMinYKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// A zero-height row at the top of the List that reports its minY in our named coordinate space.
private struct ScrollOffsetSentinel: View {
    var body: some View {
        Color.clear
            .frame(height: 0)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: ScrollMinYKey.self,
                        value: proxy.frame(in: .named("devices.scroll")).minY
                    )
                }
            }
    }
}

// MARK: - Scroll-reactive navbar glass
private struct ScrollReactiveNavGlass: View {
    /// 0...1
    let progress: CGFloat

    var body: some View {
        let base: CGFloat = 0
        let extra: CGFloat = 22 * progress

        ZStack(alignment: .bottom) {
            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(0.70 + 0.25 * progress)

            Rectangle()
                .fill(.thinMaterial)
                .opacity(0.10 + 0.35 * progress)

            LinearGradient(
                colors: [
                    .white.opacity(0.00),
                    .white.opacity(0.18 * progress),
                    .white.opacity(0.00)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .blendMode(.screen)
            .offset(x: 60 * progress)

            Rectangle()
                .frame(height: 0.5)
                .foregroundStyle(.white.opacity(0.18 * progress))
        }
        .frame(height: base + extra)
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }
}
*/
//
//  DevicesView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/25.
//  Updated: Diagnostics HUD visibility pill chooser
//

//
//  DevicesView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/25.
//  Updated: 2026-07-21
//
//  Device list with persistent Diagnostics HUD visibility chooser.
//

//
//  DevicesView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/25.
//  Updated: 2026-07-21
//
//  Device list with persistent Diagnostics HUD visibility chooser.
//
/*
import SwiftUI

struct DevicesView: View {

    // MARK: - Dependencies

    @ObservedObject var viewModel: DevicesViewModel

    // MARK: - Persistent State

    /// Must match the key used by `SSHSwiftUIDemoApp`.
    @AppStorage("hud.visible")
    private var hudVisible: Bool = true

    // MARK: - Body

    var body: some View {
        List {
            deviceRows
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Devices")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            toolbarContent
        }
        .refreshable {
            requestStatusRefresh(
                reason: "DevicesView.pullToRefresh"
            )
        }
        .task {
            requestStatusRefresh(
                reason: "DevicesView.initialTask"
            )
        }
        .onChange(of: hudVisible) { newValue in
            print(
                "[DevicesView][DiagnosticsHUD] " +
                "visibilityChanged visible=\(newValue)"
            )
        }
    }

    // MARK: - Device Rows

    @ViewBuilder
    private var deviceRows: some View {
        ForEach(viewModel.devices) { device in
            DeviceListRowButton(
                device: device,
                statuses: statusTriple(for: device),
                selectionAction: {
                    select(device)
                }
            )
        }
        .onDelete(perform: deleteDevices)
    }

    private func statusTriple(
        for device: Device
    ) -> ServiceTriple {
        viewModel.serviceStatuses[device.id]
            ?? ServiceTriple()
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(
            placement: .navigationBarLeading
        ) {
            EditButton()
        }

        ToolbarItem(
            placement: .principal
        ) {
            DiagnosticsHUDVisibilityPicker(
                isVisible: $hudVisible
            )
        }

        ToolbarItem(
            placement: .navigationBarTrailing
        ) {
            addDeviceButton
        }
    }

    private var addDeviceButton: some View {
        Button {
            print(
                "[DevicesView][Navigation] " +
                "openAddDevice"
            )

            viewModel.goToAddDevice()
        } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel("Add Device")
        .accessibilityHint(
            "Opens the new device form"
        )
    }

    // MARK: - Navigation

    private func select(
        _ device: Device
    ) {
        print(
            "[DevicesView][Navigation] " +
            "selectDevice " +
            "id=\(device.id) " +
            "name=\(device.name) " +
            "host=\(device.host) " +
            "port=\(device.port) " +
            "username=\(device.username)"
        )

        viewModel.select(device)
    }

    // MARK: - Refresh

    /// `requestRefresh` is the current single-flight refresh entry point.
    ///
    /// It schedules/coalesces the asynchronous probe internally, so this call
    /// intentionally does not use `await`.
    @MainActor
    private func requestStatusRefresh(
        reason: String
    ) {
        print(
            "[DevicesView][Refresh] " +
            "requestStart " +
            "reason=\(reason) " +
            "deviceCount=\(viewModel.devices.count)"
        )

        viewModel.requestRefresh(
            .all,
            reason: reason
        )

        print(
            "[DevicesView][Refresh] " +
            "requestSubmitted " +
            "reason=\(reason)"
        )
    }

    // MARK: - Delete

    private func deleteDevices(
        at offsets: IndexSet
    ) {
        let indexes = Array(offsets)

        print(
            "[DevicesView][Delete] " +
            "request indexes=\(indexes)"
        )

        for index in offsets {
            guard viewModel.devices.indices.contains(index) else {
                print(
                    "[DevicesView][Delete][Warning] " +
                    "invalidIndex=\(index) " +
                    "deviceCount=\(viewModel.devices.count)"
                )

                continue
            }

            let device = viewModel.devices[index]

            print(
                "[DevicesView][Delete] " +
                "device " +
                "id=\(device.id) " +
                "name=\(device.name) " +
                "host=\(device.host)"
            )
        }

        viewModel.delete(at: offsets)

        print(
            "[DevicesView][Delete] " +
            "requestForwarded"
        )
    }
}

// MARK: - Device Row Button

private struct DeviceListRowButton: View {

    let device: Device
    let statuses: ServiceTriple
    let selectionAction: () -> Void

    var body: some View {
        Button(
            action: selectionAction
        ) {
            DeviceListRowContent(
                device: device,
                statuses: statuses
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(
            "Opens the device controls"
        )
    }

    private var accessibilityLabel: String {
        [
            displayName,
            device.username,
            device.host,
            "port \(device.port)"
        ]
        .joined(separator: ", ")
    }

    private var displayName: String {
        device.name.isEmpty
            ? device.host
            : device.name
    }
}

// MARK: - Device Row Content

private struct DeviceListRowContent: View {

    let device: Device
    let statuses: ServiceTriple

    var body: some View {
        HStack(spacing: 12) {
            deviceIdentity

            Spacer(minLength: 12)

            serviceStatusDots

            disclosureIndicator
        }
        .contentShape(Rectangle())
    }

    // MARK: Identity

    private var deviceIdentity: some View {
        VStack(
            alignment: .leading,
            spacing: 4
        ) {
            Text(displayName)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Text(connectionDescription)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var displayName: String {
        device.name.isEmpty
            ? device.host
            : device.name
    }

    private var connectionDescription: String {
        "\(device.username)@\(device.host):\(device.port)"
    }

    // MARK: Status

    private var serviceStatusDots: some View {
        StatusDotsTriple(
            ssh: statuses.ssh,
            http: statuses.http,
            hls: statuses.hls,
            size: 8,
            spacing: 3
        )
    }

    // MARK: Disclosure

    private var disclosureIndicator: some View {
        Image(systemName: "chevron.right")
            .font(
                .system(
                    size: 14,
                    weight: .semibold
                )
            )
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}

// MARK: - Diagnostics HUD Visibility Picker

private struct DiagnosticsHUDVisibilityPicker: View {

    @Binding var isVisible: Bool

    var body: some View {
        Picker(
            "Diagnostics HUD visibility",
            selection: $isVisible
        ) {
            Text("Visible")
                .tag(true)

            Text("Hidden")
                .tag(false)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 170)
        .accessibilityLabel(
            "Diagnostics HUD visibility"
        )
        .accessibilityValue(
            isVisible
                ? "Visible"
                : "Hidden"
        )
        .accessibilityHint(
            "Controls whether the diagnostics HUD is displayed"
        )
    }
}
*/
//
//  DevicesView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/25.
//

/*
import SwiftUI

struct DevicesView: View {
    @ObservedObject var viewModel: DevicesViewModel

    var body: some View {
        List {
            // divider under title
            Section {
                Divider()
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .padding(.bottom, 4)
            }

            ForEach(viewModel.devices) { item in
                Button {
                    viewModel.select(item)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name.isEmpty ? item.host : item.name)
                                .font(.headline)
                            Text("\(item.username)@\(item.host):\(item.port)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        // triple service dots
                        let triple = viewModel.serviceStatuses[item.id] ?? .init()
                        StatusDotsTriple(ssh: triple.ssh, http: triple.http, hls: triple.hls, size: 8, spacing: 3)
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .onDelete(perform: viewModel.delete)
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Devices")
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                NavigationLink {
                    SettingsView()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }

            ToolbarItemGroup(placement: .navigationBarTrailing) {
                EditButton()

                Button {
                    viewModel.goToAddDevice()
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .refreshable {
            viewModel.requestRefresh(.all, reason: "DevicesView-pull-to-refresh")
        }
        .task {
            viewModel.requestRefresh(.all, reason: "DevicesView-initial-task")
        }
    }
}
*/
//
//  DevicesView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/25.
//  Updated: 2026-07-21
//
//  Device list with persistent Diagnostics HUD visibility chooser.
//

import SwiftUI

struct DevicesView: View {

    // MARK: - Dependencies

    @ObservedObject var viewModel: DevicesViewModel

    // MARK: - Persistent State

    /// Must match the key used by `SSHSwiftUIDemoApp`.
    @AppStorage("hud.visible")
    private var hudVisible: Bool = true

    // MARK: - Body

    var body: some View {
        List {
            deviceRows
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Devices")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            toolbarContent
        }
        .refreshable {
            requestStatusRefresh(
                reason: "DevicesView.pullToRefresh"
            )
        }
        .task {
            requestStatusRefresh(
                reason: "DevicesView.initialTask"
            )
        }
        .onChange(of: hudVisible) { newValue in
            print(
                "[DevicesView][DiagnosticsHUD] " +
                "visibilityChanged visible=\(newValue)"
            )
        }
    }

    // MARK: - Device Rows

    @ViewBuilder
    private var deviceRows: some View {
        ForEach(viewModel.devices) { device in
            DeviceListRowButton(
                device: device,
                statuses: statusTriple(for: device),
                selectionAction: {
                    select(device)
                }
            )
        }
        .onDelete(perform: deleteDevices)
    }

    private func statusTriple(
        for device: Device
    ) -> ServiceTriple {
        viewModel.serviceStatuses[device.id]
            ?? ServiceTriple()
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(
            placement: .navigationBarLeading
        ) {
            EditButton()
        }

        ToolbarItem(
            placement: .principal
        ) {
            DiagnosticsHUDVisibilityPicker(
                isVisible: $hudVisible
            )
        }

        ToolbarItem(
            placement: .navigationBarTrailing
        ) {
            addDeviceButton
        }
    }

    private var addDeviceButton: some View {
        Button {
            print(
                "[DevicesView][Navigation] " +
                "openAddDevice"
            )

            viewModel.goToAddDevice()
        } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel("Add Device")
        .accessibilityHint(
            "Opens the new device form"
        )
    }

    // MARK: - Navigation

    private func select(
        _ device: Device
    ) {
        print(
            "[DevicesView][Navigation] " +
            "selectDevice " +
            "id=\(device.id) " +
            "name=\(device.name) " +
            "host=\(device.host) " +
            "port=\(device.port) " +
            "username=\(device.username)"
        )

        viewModel.select(device)
    }

    // MARK: - Refresh

    /// `requestRefresh` is the current single-flight refresh entry point.
    ///
    /// It schedules/coalesces the asynchronous probe internally, so this call
    /// intentionally does not use `await`.
    @MainActor
    private func requestStatusRefresh(
        reason: String
    ) {
        print(
            "[DevicesView][Refresh] " +
            "requestStart " +
            "reason=\(reason) " +
            "deviceCount=\(viewModel.devices.count)"
        )

        viewModel.requestRefresh(
            .all,
            reason: reason
        )

        print(
            "[DevicesView][Refresh] " +
            "requestSubmitted " +
            "reason=\(reason)"
        )
    }

    // MARK: - Delete

    private func deleteDevices(
        at offsets: IndexSet
    ) {
        let indexes = Array(offsets)

        print(
            "[DevicesView][Delete] " +
            "request indexes=\(indexes)"
        )

        for index in offsets {
            guard viewModel.devices.indices.contains(index) else {
                print(
                    "[DevicesView][Delete][Warning] " +
                    "invalidIndex=\(index) " +
                    "deviceCount=\(viewModel.devices.count)"
                )

                continue
            }

            let device = viewModel.devices[index]

            print(
                "[DevicesView][Delete] " +
                "device " +
                "id=\(device.id) " +
                "name=\(device.name) " +
                "host=\(device.host)"
            )
        }

        viewModel.delete(at: offsets)

        print(
            "[DevicesView][Delete] " +
            "requestForwarded"
        )
    }
}

// MARK: - Device Row Button

private struct DeviceListRowButton: View {

    let device: Device
    let statuses: ServiceTriple
    let selectionAction: () -> Void

    var body: some View {
        Button(
            action: selectionAction
        ) {
            DeviceListRowContent(
                device: device,
                statuses: statuses
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(
            "Opens the device controls"
        )
    }

    private var accessibilityLabel: String {
        [
            displayName,
            device.username,
            device.host,
            "port \(device.port)"
        ]
        .joined(separator: ", ")
    }

    private var displayName: String {
        device.name.isEmpty
            ? device.host
            : device.name
    }
}

// MARK: - Device Row Content

private struct DeviceListRowContent: View {

    let device: Device
    let statuses: ServiceTriple

    var body: some View {
        HStack(spacing: 12) {
            deviceIdentity

            Spacer(minLength: 12)

            serviceStatusDots

            disclosureIndicator
        }
        .contentShape(Rectangle())
    }

    // MARK: Identity

    private var deviceIdentity: some View {
        VStack(
            alignment: .leading,
            spacing: 4
        ) {
            Text(displayName)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Text(connectionDescription)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var displayName: String {
        device.name.isEmpty
            ? device.host
            : device.name
    }

    private var connectionDescription: String {
        "\(device.username)@\(device.host):\(device.port)"
    }

    // MARK: Status

    private var serviceStatusDots: some View {
        StatusDotsTriple(
            ssh: statuses.ssh,
            http: statuses.http,
            hls: statuses.hls,
            size: 8,
            spacing: 3
        )
    }

    // MARK: Disclosure

    private var disclosureIndicator: some View {
        Image(systemName: "chevron.right")
            .font(
                .system(
                    size: 14,
                    weight: .semibold
                )
            )
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}

// MARK: - Diagnostics HUD Visibility Picker

private struct DiagnosticsHUDVisibilityPicker: View {

    @Binding var isVisible: Bool

    var body: some View {
        Picker(
            "Diagnostics HUD visibility",
            selection: $isVisible
        ) {
            Text("Visible")
                .tag(true)

            Text("Hidden")
                .tag(false)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 170)
        .accessibilityLabel(
            "Diagnostics HUD visibility"
        )
        .accessibilityValue(
            isVisible
                ? "Visible"
                : "Hidden"
        )
        .accessibilityHint(
            "Controls whether the diagnostics HUD is displayed"
        )
    }
}
