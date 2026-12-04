import Combine
import ExternalAccessory
import Foundation

struct AccessorySnapshot: Equatable {
  let name: String
  let manufacturer: String
  let modelNumber: String
  let firmwareRevision: String
  let hardwareRevision: String
  let protocolStrings: [String]
  let isConnected: Bool

  func matchingProtocols(declared: Set<String>) -> [String] {
    declared.intersection(protocolStrings).sorted()
  }
}

enum AccessoryChange {
  case connected
  case disconnected
}

enum DiscoveryTrigger: String {
  case initial = "al abrir EcoSync"
  case foreground = "al volver a EcoSync"
  case manual = "por actualización manual"
  case accessoryChange = "por cambio de conexión"
}

enum AccessoryDiscoveryEvent: Equatable {
  case started(DiscoveryTrigger)
  case completed(accessoryCount: Int)
  case accessoryConnected
  case accessoryDisconnected
  case compatibleProtocols(accessoryCount: Int, protocolCount: Int)
  case noAccessibleAccessory

  var message: String {
    switch self {
    case .started(let trigger):
      "Inició la búsqueda de accesorios \(trigger.rawValue)."
    case .completed(let count):
      "Terminó la búsqueda de accesorios. Dispositivos visibles: \(count)."
    case .accessoryConnected:
      "ExternalAccessory notificó una conexión."
    case .accessoryDisconnected:
      "ExternalAccessory notificó una desconexión."
    case .compatibleProtocols(let accessories, let protocols):
      "Se encontraron protocolos declarados compatibles. Accesorios con coincidencias: \(accessories). Protocolos distintos: \(protocols)."
    case .noAccessibleAccessory:
      "ExternalAccessory no reportó accesorios visibles."
    }
  }
}

@MainActor
protocol ExternalAccessorySource {
  var connectedAccessories: [AccessorySnapshot] { get }
  func observeChanges(_ onChange: @escaping (AccessoryChange) -> Void) -> AnyCancellable
}

@MainActor
struct SystemExternalAccessorySource: ExternalAccessorySource {
  var connectedAccessories: [AccessorySnapshot] {
    EAAccessoryManager.shared().connectedAccessories.map { accessory in
      AccessorySnapshot(
        name: accessory.name,
        manufacturer: accessory.manufacturer,
        modelNumber: accessory.modelNumber,
        firmwareRevision: accessory.firmwareRevision,
        hardwareRevision: accessory.hardwareRevision,
        protocolStrings: accessory.protocolStrings,
        isConnected: accessory.isConnected
      )
    }
  }

  func observeChanges(_ onChange: @escaping (AccessoryChange) -> Void) -> AnyCancellable {
    let manager = EAAccessoryManager.shared()
    let center = NotificationCenter.default
    let changes: [(Notification.Name, AccessoryChange)] = [
      (.EAAccessoryDidConnect, .connected),
      (.EAAccessoryDidDisconnect, .disconnected)
    ]
    let observers = changes.map { name, change in
      center.addObserver(forName: name, object: manager, queue: nil) { _ in
        DispatchQueue.main.async { onChange(change) }
      }
    }
    // Registration is app-wide and also used by SDL. Removing our observers must leave SDL subscribed.
    manager.registerForLocalNotifications()
    return AnyCancellable {
      for observer in observers { center.removeObserver(observer) }
    }
  }
}

@MainActor
final class AccessoryDiscoveryService: ObservableObject {
  @Published private(set) var accessories: [AccessorySnapshot] = []
  @Published private(set) var lastDiscovery: Date?

  private let source: any ExternalAccessorySource
  private let declaredProtocols: Set<String>
  private var observation: AnyCancellable?
  private var onEvent: ((AccessoryDiscoveryEvent) -> Void)?

  init(
    source: any ExternalAccessorySource,
    declaredProtocols: Set<String> = AccessoryDiscoveryService.protocolDeclarations()
  ) {
    self.source = source
    self.declaredProtocols = declaredProtocols
  }

  nonisolated static func protocolDeclarations(in bundle: Bundle = .main) -> Set<String> {
    Set(bundle.object(forInfoDictionaryKey: "UISupportedExternalAccessoryProtocols") as? [String] ?? [])
  }

  func activate(onEvent: @escaping (AccessoryDiscoveryEvent) -> Void) {
    self.onEvent = onEvent
    if observation == nil {
      observation = source.observeChanges { [weak self] change in
        guard let self else { return }
        self.onEvent?(change == .connected ? .accessoryConnected : .accessoryDisconnected)
        self.discover(trigger: .accessoryChange)
      }
      discover(trigger: .initial)
    } else {
      discover(trigger: .foreground)
    }
  }

  func refresh() {
    discover(trigger: .manual)
  }

  func matchingProtocols(for accessory: AccessorySnapshot) -> [String] {
    accessory.matchingProtocols(declared: declaredProtocols)
  }

  private func discover(trigger: DiscoveryTrigger) {
    onEvent?(.started(trigger))
    let snapshot = source.connectedAccessories
    accessories = snapshot
    lastDiscovery = Date()

    let matches = snapshot.map(matchingProtocols).filter { !$0.isEmpty }
    if !matches.isEmpty {
      onEvent?(.compatibleProtocols(accessoryCount: matches.count, protocolCount: Set(matches.flatMap { $0 }).count))
    }
    if snapshot.isEmpty {
      onEvent?(.noAccessibleAccessory)
    }
    onEvent?(.completed(accessoryCount: snapshot.count))
  }
}
