import SwiftUI
import MapKit
import UniformTypeIdentifiers
import LocsimCore

struct ContentView: View {
    @ObservedObject var model: LocsimModel
    @State private var showPairingImporter = false
    @State private var setupExpanded = true
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Label(model.stateLabel, systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.cyan)
                    MapReader { proxy in
                        Map(position: $model.camera) {
                            if let selection = model.selection {
                                Marker("Selected simulation location", coordinate: CLLocationCoordinate2D(latitude: selection.latitude, longitude: selection.longitude))
                            }
                        }
                        .mapStyle(.standard(elevation: .realistic))
                        .onTapGesture { point in
                            if let coordinate = proxy.convert(point, from: .local) { model.select(coordinate) }
                        }
                    }
                    .frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 22))
                    Text("The pin is your selected simulation target, not a reading from the phone.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        TextField("Search for a place", text: $model.query).onSubmit { model.search() }
                        Button("Search", systemImage: "magnifyingglass") { model.search() }.labelStyle(.iconOnly)
                    }.textFieldStyle(.roundedBorder)
                    ForEach(Array(model.searchResults.enumerated()), id: \.offset) { _, item in
                        Button {
                            model.select(item.placemark.coordinate); model.searchResults = []
                        } label: {
                            VStack(alignment: .leading) {
                                Text(item.name ?? "Place")
                                Text(item.placemark.title ?? "").font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    DisclosureGroup("Enter coordinates") {
                        VStack {
                            TextField("Latitude", text: $model.latitude)
                            TextField("Longitude", text: $model.longitude)
                            Button("Select coordinates") { model.selectCoordinates() }
                        }.textFieldStyle(.roundedBorder).padding(.top, 8)
                    }
                    if let selection = model.selection { Text(selection.formatted).monospacedDigit().font(.subheadline) }
                    Button { Task { await model.setLocation() } } label: {
                        Label("Set simulated location", systemImage: "mappin.and.ellipse").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).disabled(!model.canSet)
                    Button(role: .destructive) { Task { await model.restore() } } label: {
                        Label("Restore real location", systemImage: "location.fill").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered).disabled(model.busy || model.state == .disconnected)
                    if model.busy { ProgressView("Working with iPhone…") }
                    Text(model.message).font(.callout).textSelection(.enabled)
                        .accessibilityLabel("Session status: " + model.message)
                    Divider()
                    CellularSetupView(model: model, network: model.network)
                    DisclosureGroup("Device setup", isExpanded: $setupExpanded) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("1. Enable Developer Mode.\n2. Pair and mount the developer image using your Mac.\n3. Import the remote pairing plist.\n4. Connect LocalDevVPN, then connect below.")
                                .font(.footnote).foregroundStyle(.secondary)
                            Button(model.hasPairing ? "Replace pairing record" : "Import pairing record") { showPairingImporter = true }
                                .disabled(model.busy || model.state != .disconnected || model.cellularFlow.locksControls)
                            TextField("Remote pairing port (automatic)", text: $model.pairingPort)
                                .keyboardType(.numberPad).textFieldStyle(.roundedBorder).disabled(model.busy || isSimulating || model.cellularFlow.locksControls)
                            Text("Leave empty to discover this iPhone’s port. Enter a port only if verified; do not guess.")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(model.connectionDetail).font(.caption).monospacedDigit().textSelection(.enabled)
                            Button("Connect developer service") { Task { await model.connect() } }
                                .disabled(model.busy || !model.hasPairing || isSimulating || model.cellularFlow.locksControls)
                        }.padding(.top, 8)
                    }
                    Text("Locsim V2 · Free · Experimental iOS 27.0.1 prototype\nBackground and third-party app behavior require device testing.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding()
            }
            .navigationTitle("Locsim")
            .fileImporter(isPresented: $showPairingImporter, allowedContentTypes: [.data]) { result in
                switch result {
                case .success(let url): model.importPairing(url)
                case .failure(let error): model.message = error.localizedDescription
                }
            }
        }
    }
    private var isSimulating: Bool {
        if case .simulating = model.state { return true }; return false
    }
}
