import CoreGraphics
import Foundation

private struct AxisState: Sendable {
    var value: Double
    var velocity = 0.0
    var pp = 4.0
    var pv = 0.0
    var vv: Double

    mutating func predict(_ dt: Double, noise: Double) {
        value += velocity * dt
        pp += dt * (2 * pv + dt * vv) + noise * dt * dt * dt / 3
        pv += dt * vv + noise * dt * dt / 2
        vv += noise * dt
    }

    mutating func observe(_ measured: Double, variance: Double, limit: Double) {
        let delta = measured - value
        let positionGain = pp / (pp + variance)
        let velocityGain = pv / (pp + variance)
        value += positionGain * delta
        velocity = min(limit, max(-limit, velocity + velocityGain * delta))
        vv = max(0, vv - velocityGain * pv)
        pv = velocityGain * variance
        pp = positionGain * variance
    }

    mutating func coast(_ factor: Double) {
        velocity *= factor
        pv *= factor
        vv *= factor * factor
    }
}

private struct Track: Sendable {
    let id: Int
    let classID: Int
    var hits = 1
    var seen: Double
    var match: Int?
    var last: CGRect
    var x: AxisState
    var y: AxisState
    var w: AxisState
    var h: AxisState

    init(id: Int, box: Detection, index: Int, time: Double) {
        self.id = id
        classID = box.classID
        last = box.rect
        seen = time
        match = index
        x = AxisState(value: last.midX, vv: 160_000)
        y = AxisState(value: last.midY, vv: 160_000)
        w = AxisState(value: last.width, vv: 1_600)
        h = AxisState(value: last.height, vv: 1_600)
    }

    var center: CGPoint { CGPoint(x: x.value, y: y.value) }

    mutating func predict(_ dt: Double) {
        match = nil
        x.predict(dt, noise: 240_000)
        y.predict(dt, noise: 240_000)
        w.predict(dt, noise: 2_400)
        h.predict(dt, noise: 2_400)
        w.value = max(0.001, w.value)
        h.value = max(0.001, h.value)
    }

    mutating func coast(_ factor: Double) {
        x.coast(factor)
        y.coast(factor)
        w.coast(factor)
        h.coast(factor)
    }

    mutating func update(_ box: Detection, index: Int, time: Double, sticky: Bool) {
        let r = box.rect
        if sticky {
            x.observe(r.midX, variance: 2, limit: 2_500)
            y.observe(r.midY, variance: 2, limit: 2_500)
            w.observe(r.width, variance: 9, limit: 400)
            h.observe(r.height, variance: 9, limit: 400)
        } else {
            let dt = max(0.001, time - seen)
            let speed = CGPoint(x: x.velocity, y: y.velocity)
            let measured = (r.center - last.center) * (1 / dt)
            let velocity = speed + (measured - speed) * (1 - exp(-dt / 0.025))
            let scale = 2_500 / max(2_500, velocity.length)
            x.velocity = velocity.x * scale
            y.velocity = velocity.y * scale
            x.value += (r.midX - x.value) * 0.85
            y.value += (r.midY - y.value) * 0.85
            w.value += (r.width - w.value) * 0.80
            h.value += (r.height - h.value) * 0.80
        }
        hits += 1
        match = index
        seen = time
        last = r
    }

    func cost(_ box: Detection, radius: Double, sticky: Bool, rescue: Bool) -> Double {
        guard box.classID == classID else { return .infinity }
        var distance = (center - box.rect.center).length
        var predicted = CGRect(x: x.value - w.value / 2, y: y.value - h.value / 2, width: w.value, height: h.value)
        if distance > radius {
            distance = (last.center - box.rect.center).length
            if distance > radius { return .infinity }
            predicted = last
        }
        let overlap = predicted.iou(box.rect)
        if rescue && overlap < 0.25 { return .infinity }
        let dw = log(box.rect.width / w.value)
        let dh = log(box.rect.height / h.value)
        let growth = (dw + dh) / 2
        let penalty = (sticky && growth > 0 ? 1.25 : 0.35) * abs(growth) + 1.25 * abs(dw - dh)
        return 1 - overlap + distance / max(1, hypot(w.value, h.value)) + penalty
    }
}

struct TargetSelector: Sendable {
    private var tracks: [Track] = []
    private var nextID = 0
    private var lockedID: Int?
    private var lastTime: Double?
    private var lockSeen = 0.0
    var hasLock: Bool { lockedID != nil }

    mutating func expire(time: Double, grace: Double, sticky: Bool) -> Bool {
        guard sticky, hasLock, time - lockSeen > grace else { return false }
        tracks.removeAll { time - $0.seen > grace }
        lockedID = nil
        return true
    }

    /// Track in global coordinates to keep identity when a crop follows the pointer.
    mutating func select(_ input: [Detection], settings s: AimSettings, time: Double, sticky: Bool,
                         fov: Double, crop: CGRect) -> (target: Detection?, adjustment: CGPoint, changed: Bool) {
        let dt = time - (lastTime ?? time)
        lastTime = time
        let grace = s.stickyGrace / 1_000
        let minimum = Float(s.minimumConfidence / 100)
        tracks.removeAll { time - $0.seen > ($0.match == nil ? grace : max(0.15, grace)) }
        for i in tracks.indices { tracks[i].predict(dt) }
        let boxes = input.map { $0.translated(crop.origin) }
        associate(boxes, settings: s, time: time, sticky: sticky)
        let retention = exp(-dt / 0.080)
        tracks.removeAll { $0.match == nil && (!sticky || time - $0.seen > grace || !crop.contains($0.last.center)) }
        for i in tracks.indices where tracks[i].match == nil { tracks[i].coast(retention) }

        // Bound stale hypotheses when a detector invents new identities on every frame.
        // Keep every current measurement, the lock and the most recently seen coasting tracks.
        if tracks.count > 256 {
            let remaining = 256 - tracks.filter { $0.match != nil || $0.id == lockedID }.count
            let misses = tracks.indices.filter { tracks[$0].match == nil && tracks[$0].id != lockedID }
            let remove = Set(misses.sorted { tracks[$0].seen > tracks[$1].seen }.dropFirst(max(0, remaining)).map { tracks[$0].id })
            tracks.removeAll { remove.contains($0.id) }
        }

        var best = Double.infinity
        var choice: Track?
        for track in tracks {
            if sticky, track.id == lockedID {
                lockSeen = track.seen
                guard let j = track.match else { return (nil, .zero, false) }
                return (input[j], track.center - boxes[j].rect.center, false)
            }
            guard let j = track.match, Float(boxes[j].confidence) >= minimum else { continue }
            let distance = (s.aimPoint(boxes[j].rect) - crop.center).length
            if distance <= fov / 2 && distance < best {
                best = distance
                choice = track
            }
        }
        let changed = lockedID != choice?.id
        lockedID = choice?.id
        if hasLock { lockSeen = time }
        return (choice?.match.map { input[$0] }, .zero, changed)
    }

    private mutating func associate(_ boxes: [Detection], settings s: AimSettings, time: Double, sticky: Bool) {
        guard !boxes.isEmpty else { return }
        let minimum = Float(s.minimumConfidence / 100)
        var used = Array(repeating: false, count: boxes.count)
        if !tracks.isEmpty {
            if sticky {
                for pass in [Pass.confirmed, .tentative, .rescue] {
                    if pass == .rescue && !hasLock { break }
                    let rows = tracks.indices.filter { i in
                        let confirmed = tracks[i].hits >= 2 || tracks[i].id == lockedID
                        return tracks[i].match == nil && (pass == .rescue || confirmed == (pass == .confirmed))
                    }
                    guard !rows.isEmpty else { continue }
                    let cols = boxes.indices.filter { !used[$0] && (Float(boxes[$0].confidence) < minimum) == (pass == .rescue) }
                    guard !cols.isEmpty else { continue }
                    let limit = s.lockStrictness * (pass == .rescue ? 0.75 : 1)
                    let transpose = rows.count > cols.count
                    let n = min(rows.count, cols.count)
                    let m = max(rows.count, cols.count)
                    let blocked = 10_000.0
                    var costs = Array(repeating: blocked, count: n * m)
                    var allowed = false
                    for (i, row) in rows.enumerated() {
                        for (j, col) in cols.enumerated() {
                            let cost = tracks[row].cost(boxes[col], radius: s.stickyThreshold, sticky: true, rescue: pass == .rescue)
                            if cost <= limit {
                                costs[transpose ? j * m + i : i * m + j] = cost
                                allowed = true
                            }
                        }
                    }
                    guard allowed else { continue }
                    for (i, j) in assignment(costs, rows: n, columns: m) where costs[i * m + j] != blocked {
                        let track = rows[transpose ? j : i]
                        let index = cols[transpose ? i : j]
                        tracks[track].update(boxes[index], index: index, time: time, sticky: true)
                        used[index] = true
                    }
                }
            } else {
                var pairs = [(Double, Int, Int)]()
                for i in tracks.indices {
                    for j in boxes.indices where Float(boxes[j].confidence) >= minimum {
                        let cost = tracks[i].cost(boxes[j], radius: s.stickyThreshold, sticky: false, rescue: false)
                        if cost.isFinite { pairs.append((cost, i, j)) }
                    }
                }
                pairs.sort(by: <)
                for (_, i, j) in pairs where !used[j] && tracks[i].match == nil {
                    tracks[i].update(boxes[j], index: j, time: time, sticky: false)
                    used[j] = true
                }
            }
        }
        for j in boxes.indices where !used[j] && Float(boxes[j].confidence) >= minimum {
            tracks.append(Track(id: nextID, box: boxes[j], index: j, time: time))
            nextID += 1
        }
    }

    private enum Pass { case confirmed, tentative, rescue }
}

/// Rectangular minimum-cost assignment by shortest augmenting paths, with the smaller side as rows.
func assignment(_ costs: [Double], rows: Int, columns: Int) -> [(Int, Int)] {
    guard rows > 0, rows <= columns else { return [] }
    var rowCost = Array(repeating: 0.0, count: rows + 1)
    var colCost = Array(repeating: 0.0, count: columns + 1)
    var match = Array(repeating: 0, count: columns + 1)
    var parent = match
    for root in 1...rows {
        match[0] = root
        var col = 0
        var distance = Array(repeating: Double.infinity, count: columns + 1)
        var used = Array(repeating: false, count: columns + 1)
        repeat {
            used[col] = true
            let row = match[col]
            var delta = Double.infinity
            var next = 0
            for j in 1...columns where !used[j] {
                let cost = costs[(row - 1) * columns + j - 1] - rowCost[row] - colCost[j]
                if cost < distance[j] {
                    distance[j] = cost
                    parent[j] = col
                }
                if distance[j] < delta || (distance[j] == delta && match[next] != 0 && match[j] == 0) {
                    delta = distance[j]
                    next = j
                }
            }
            for j in 0...columns {
                if used[j] {
                    rowCost[match[j]] += delta
                    colCost[j] -= delta
                } else {
                    distance[j] -= delta
                }
            }
            col = next
        } while match[col] != 0
        repeat {
            let previous = parent[col]
            match[col] = match[previous]
            col = previous
        } while col != 0
    }
    return (1...columns).compactMap { j in match[j] == 0 ? nil : (match[j] - 1, j - 1) }
}
