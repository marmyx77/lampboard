import AVFoundation
import LampBoardCore
import SwiftUI
import UIKit
import VisionKit

/// Pairing with a Mac (§2.4): its QR code scanned (or its link pasted), or a Mac
/// found on this network and the code its screen shows, typed. Then the Mac's
/// person compares this phone's fingerprints and says yes; then the Mac is a
/// machine like the others, its rows in the column.
struct PairMacView: View {
    enum Start: Equatable {
        case scan
        case invitation(MacPairingInvitation)
        case found(FoundMac)
    }

    let start: Start
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var pairer = MacPairer()
    @State private var pasted = ""
    @State private var code = ""
    @State private var problem: String?
    @State private var scanning = false

    var body: some View {
        NavigationStack {
            Form {
                switch pairer.step {
                case .idle, .failed:
                    entry
                    if case .failed(let why) = pairer.step {
                        Section {
                            Label(why, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(Theme.ink)
                                .accessibilityIdentifier("pair.failed")
                        }
                    }
                case .connecting(let address):
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Reaching the Mac at \(address)…").foregroundStyle(Theme.muted)
                        }
                        .accessibilityIdentifier("pair.connecting")
                    }
                case .waitingForMac(let read, let action):
                    waiting(read: read, action: action)
                case .paired(let machine):
                    paired(machine)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle("Pair a Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if case .paired = pairer.step { EmptyView() } else {
                        Button("Cancel") { pairer.cancel(); dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if case .paired = pairer.step {
                        Button("Done") { dismiss() }.accessibilityIdentifier("pair.done")
                    }
                }
            }
            .sheet(isPresented: $scanning) {
                QRScannerSheet { text in
                    scanning = false
                    take(text)
                }
                .preferredColorScheme(.dark)
            }
            .onAppear {
                MacBrowser.shared.watch()
                if case .invitation(let invitation) = start { pairer.pair(invitation, store: store) }
            }
            .onDisappear { MacBrowser.shared.unwatch() }
        }
    }

    // MARK: - Steps

    @ViewBuilder
    private var entry: some View {
        if case .found(let mac) = start {
            Section {
                LabeledContent("Mac", value: mac.name)
                if let fingerprint = mac.fingerprint {
                    LabeledContent("Key starts", value: fingerprint).font(.system(.body, design: .monospaced))
                }
                TextField("Code shown on the Mac", text: $code)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
                    .accessibilityIdentifier("pair.code")
                Button("Pair") { pairer.pair(found: mac, code: code, store: store) }
                    .disabled(code.filter { !$0.isWhitespace && $0 != "-" }.count != MacPairingCode.length)
                    .accessibilityIdentifier("pair.submit")
            } header: {
                Text("Found on this network")
            } footer: {
                Text("On the Mac: LampBoard › Settings › iPhone & iPad › Pair. Type the twelve letters and digits under the QR code, or scan the code instead.")
            }
        }
        Section {
            Button {
                scanning = true
            } label: {
                Label("Scan the Mac's QR code", systemImage: "qrcode.viewfinder")
            }
            .accessibilityIdentifier("pair.scan")
        } footer: {
            Text("On the Mac: LampBoard › Settings › iPhone & iPad › Pair. The code works once, for two minutes. The Camera app reads it too.")
        }
        Section {
            TextField("lampboard://pair?…", text: $pasted)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("pair.link")
            Button("Pair with this link") { take(pasted) }
                .disabled(pasted.isEmpty)
                .accessibilityIdentifier("pair.linkSubmit")
            if let problem {
                Text(problem).foregroundStyle(Theme.warning).accessibilityIdentifier("pair.linkProblem")
            }
        } header: {
            Text("Or paste the link")
        }
    }

    private func waiting(read: String, action: String) -> some View {
        Section {
            HStack(spacing: 10) {
                ProgressView()
                Text("Waiting for the Mac…").foregroundStyle(Theme.ink)
            }
            LabeledContent("Read key", value: String(read.prefix(20)) + "…")
                .font(.system(.footnote, design: .monospaced))
            LabeledContent("Action key", value: String(action.prefix(20)) + "…")
                .font(.system(.footnote, design: .monospaced))
        } footer: {
            Text("The Mac shows this phone's name and these two fingerprints. Check they match, then click Pair there.")
        }
        .accessibilityIdentifier("pair.waiting")
    }

    private func paired(_ machine: Machine) -> some View {
        Section {
            Label("\(machine.name) is paired", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.ink)
                .accessibilityIdentifier("pair.paired")
        } footer: {
            Text("Its sessions are in the column now. Terminal and actions on the Mac's sessions open once «Terminal and actions from iPhone & iPad» is on there, behind Face ID.")
        }
    }

    private func take(_ text: String) {
        switch MacPairingPlan.invitation(from: text) {
        case .success(let invitation):
            problem = nil
            pairer.pair(invitation, store: store)
        case .failure(let why):
            problem = why.localizedDescription
        }
    }
}

/// The camera, reading QR codes until one is a LampBoard code. VisionKit's
/// scanner where the device has it; where it does not (the simulator, a
/// device without the Neural Engine), the sheet says so and the link field
/// stays the way.
struct QRScannerSheet: View {
    let found: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    QRScanner(found: found).ignoresSafeArea()
                } else {
                    ContentUnavailableView("No camera scanner here",
                                           systemImage: "camera.metering.unknown",
                                           description: Text("Paste the Mac's link instead, or open the code with the Camera app: it opens LampBoard."))
                        .accessibilityIdentifier("pair.noScanner")
                }
            }
            .background(Theme.window)
            .navigationTitle("Scan the Mac's code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

private struct QRScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                qualityLevel: .balanced, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        private var done = false
        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in items {
                guard !done, case .barcode(let code) = item, let text = code.payloadStringValue,
                      text.hasPrefix(MacPairingInvitation.scheme + "://pair") else { continue }
                done = true
                scanner.stopScanning()
                found(text)
            }
        }
    }
}

/// The Macs on this network, as a list to pair from: the welcome and
/// Settings › Machines. A denied Local Network permission says so, with the
/// way to Settings.
struct FoundMacsSection: View {
    @Environment(LightsStore.self) private var store
    let pair: (FoundMac) -> Void

    var body: some View {
        let browser = MacBrowser.shared
        let paired = Set(store.machines.compactMap(\.shortFingerprint))
        let fresh = browser.found.filter { mac in mac.fingerprint.map { !paired.contains($0) } ?? true }
        Section {
            if browser.permission == .denied {
                LocalNetworkDenied()
            } else if fresh.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Looking for Macs with LampBoard…").foregroundStyle(Theme.muted)
                }
                .accessibilityIdentifier("found.looking")
            } else {
                ForEach(fresh) { mac in
                    Button { pair(mac) } label: {
                        HStack {
                            Image(systemName: "laptopcomputer").foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mac.name).foregroundStyle(Theme.ink)
                                Text(mac.fingerprint.map { "Key starts \($0)" } ?? "On this network")
                                    .font(.footnote).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Text("Pair").foregroundStyle(Theme.accent)
                        }
                    }
                    .accessibilityIdentifier("found.\(mac.name)")
                }
            }
        } header: {
            Text("Macs on this network")
        } footer: {
            Text("LampBoard for Mac 2.4 or later, with a device to pair shown in its Settings › iPhone & iPad.")
        }
        .onAppear { browser.watch() }
        .onDisappear { browser.unwatch() }
    }
}

/// Local Network refused: never an empty list, the reason and the way back.
struct LocalNetworkDenied: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Local Network is off for LampBoard", systemImage: "wifi.slash")
                .foregroundStyle(Theme.ink)
            Text("Without it LampBoard cannot find your Mac at home. Macs already paired are still reached by their saved addresses and over Tailscale.")
                .font(.footnote).foregroundStyle(Theme.muted)
            Button("Open iOS Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .accessibilityIdentifier("found.openSettings")
        }
        .accessibilityIdentifier("found.denied")
    }
}
