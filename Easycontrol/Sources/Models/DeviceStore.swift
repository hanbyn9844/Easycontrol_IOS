import Foundation
import Combine
import SwiftUI

@MainActor
final class DeviceStore: ObservableObject {
    static let shared = DeviceStore()

    @Published private(set) var devices: [Device] = []

    private let fileURL: URL

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.fileURL = docs.appendingPathComponent("devices.json")
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Device].self, from: data) else {
            devices = []
            return
        }
        devices = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(devices) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    func device(for uuid: String) -> Device? {
        devices.first { $0.uuid == uuid }
    }

    func upsert(_ device: Device) {
        if let idx = devices.firstIndex(where: { $0.uuid == device.uuid }) {
            devices[idx] = device
        } else {
            devices.append(device)
        }
        save()
    }

    func delete(_ device: Device) {
        devices.removeAll { $0.uuid == device.uuid }
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        devices.move(fromOffsets: source, toOffset: destination)
        save()
    }

    func updateBrand(uuid: String, brand: String) {
        let normalized = brand.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty,
              let idx = devices.firstIndex(where: { $0.uuid == uuid }),
              devices[idx].cachedBrand != normalized else { return }
        devices[idx].cachedBrand = normalized
        save()
    }

    func updateLastRoute(uuid: String, route: String) {
        guard route == "lan" || route == "wan",
              let idx = devices.firstIndex(where: { $0.uuid == uuid }),
              devices[idx].lastSuccessfulRoute != route else { return }
        devices[idx].lastSuccessfulRoute = route
        save()
    }
}
