import SwiftUI
import LocsimCore

struct CellularSetupView: View {
    @ObservedObject var model: LocsimModel
    @ObservedObject var network: NetworkStatus
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Cellular setup · experimental", systemImage: "antenna.radiowaves.left.and.right")
                .font(.headline)
            Text(network.label).font(.caption).foregroundStyle(.secondary)
            switch model.cellularFlow.stage {
            case .idle, .failed:
                Text("Choose a test location first. Turn Wi-Fi off in Settings, check mobile data works, and connect LocalDevVPN. This setup briefly interrupts calls and data with two manual Airplane Mode changes. Keep Locsim open between steps.")
                    .font(.footnote)
                if case .failed(let message) = model.cellularFlow.stage {
                    Text(message).font(.footnote).foregroundStyle(.orange)
                }
                Button("Prepare cellular start") { Task { await model.prepareCellular() } }
                    .disabled(model.busy || !model.hasPairing || model.selection == nil || model.restorationNeeded || !network.snapshot.cellularOnly)
            case .waitingForOffline:
                Text("1. Turn Airplane Mode ON. Keep Wi-Fi OFF. Leave LocalDevVPN connected, then return here. The next button starts simulation at your selected location.")
                Button("Start selected location while offline") { Task { await model.startOfflineCellular() } }
                    .disabled(model.busy || !network.snapshot.offline)
            case .connectingOffline:
                ProgressView("Opening the local session…")
            case .waitingForCellular:
                Text("2. Turn Airplane Mode OFF. Keep Wi-Fi OFF and LocalDevVPN connected. Wait for 4G/5G, then return here. The location session must stay open.")
                Button("Verify on mobile data") { Task { await model.verifyCellular() } }
                    .disabled(model.busy || !network.snapshot.cellularOnly)
            case .verifying:
                ProgressView("Checking the existing session over mobile data…")
            case .active:
                Label("Cellular session verified", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Text("The same session answered after mobile data returned. This is experimental; iOS can still suspend the app or close the session.")
                    .font(.footnote).foregroundStyle(.secondary)
                if let heartbeat = model.lastHeartbeat {
                    HStack { Text("Last device response:"); Text(heartbeat, style: .relative) }.font(.caption)
                }
            }
            if model.cellularFlow.locksControls {
                Button("Cancel setup / restore") { Task { await model.cancelCellular() } }.disabled(model.busy)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}
