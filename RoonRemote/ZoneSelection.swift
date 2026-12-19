import Foundation

enum ZoneSelection {
  /// Zone updates arrive every second while music plays. Keep the switches
  /// the listener is editing until Roon reports a different group.
  static func group(
    incoming: Set<String>,
    current: Set<String>,
    pending: Set<String>
  ) -> (current: Set<String>, pending: Set<String>) {
    incoming == current ? (current, pending) : (incoming, incoming)
  }

  /// Roon treats the first output in a group as the main one: it names the
  /// group and keeps playing when the group splits. Keep the room being
  /// grouped first, and ungroup only the outputs switched off so the rest of
  /// the group stays together.
  static func groupingPlan(
    main: String,
    current: [String],
    pending: Set<String>
  ) -> (ungroup: [String], group: [String]) {
    let desired = pending.union([main])
    let ungroup = current.filter { !desired.contains($0) }
    let added = desired.subtracting(current).sorted()
    // Regrouping an unchanged group makes Roon replace the zone, so only send
    // a group request when a room is joining.
    let others = current.filter { $0 != main && desired.contains($0) } + added
    let group = added.isEmpty ? [] : [main] + others
    return (ungroup, group)
  }

  struct Snapshot {
    var zones: [Zone]
    var selectedZoneId: String
  }

  /// SYNC contains the complete room list. Retain track details for rooms that
  /// still exist, but never keep sending commands to a room Roon has removed.
  ///
  /// Grouping or ungrouping replaces Roon's zones with new IDs. `followOutputs`
  /// lists the selected room's outputs, main output first, so the selection
  /// moves to the new zone that holds them instead of the first room by name.
  static func reconcile(
    current: [Zone],
    selectedZoneId: String,
    state: ApiStatePayload,
    followOutputs: [String] = []
  ) -> Snapshot {
    let incoming = state.zones.map { description in
      var zone = current.first { $0.id == description.zoneId } ?? Zone(
        id: description.zoneId, name: description.displayName, track: nil, state: .stopped
      )
      zone.name = description.displayName
      return zone
    }
    guard state.state == .sync else {
      // A reconnect can briefly report no rooms. Wait for a complete snapshot
      // before replacing the saved selection or discarding the last room state.
      let newZones = incoming.filter { candidate in !current.contains { $0.id == candidate.id } }
      return Snapshot(zones: current + newZones, selectedZoneId: selectedZoneId)
    }
    if incoming.contains(where: { $0.id == selectedZoneId }) {
      return Snapshot(zones: incoming, selectedZoneId: selectedZoneId)
    }
    let followed = followOutputs.lazy.compactMap { outputId in
      state.outputs.first { $0.outputId == outputId }?.zoneId
    }.first { zoneId in incoming.contains { $0.id == zoneId } }
    let selection = followed ?? incoming.first?.id ?? ""
    return Snapshot(zones: incoming, selectedZoneId: selection)
  }
}
