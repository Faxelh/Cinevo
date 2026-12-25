import Foundation

/// Mémoire de la reconnaissance, sur le disque (hors du fil principal).
///
/// - `manifest.jsonl` : une ligne par morceau, ajoutée dès qu'il est écouté. Fermer l'app ne fait donc rien perdre.
/// - `songs/<n>.bin` : empreintes des derniers morceaux, utilisables tout de suite.
/// - `index-<g>.bin` : toutes les autres, réunies et triées. Le fichier est lu sur le disque, pas chargé en mémoire.
actor SoundStore {
    struct Entry: Sendable {
        let number: UInt16
        let path: String
        let title: String
        let size: Int64
        let thumbnail: String?
    }

    struct Found: Sendable {
        let entry: Entry
        let score: Int
        /// Début de l'extrait dans le morceau, en secondes.
        let position: Double
    }

    /// Une ligne du manifeste : en-tête (`next`), morceau (`p` présent) ou morceau oublié (`n` seul).
    private struct Line: Codable {
        var n: UInt16 = 0
        var p: String?
        var t: String?
        var s: Int64?
        var i: String?
        var m: Bool?
        var next: Int?
        var index: Int?
    }

    private let folder: URL
    private var loaded = false
    private var entries: [UInt16: Entry] = [:]
    /// Morceaux dont les empreintes sont encore dans `songs/`.
    private var fresh: Set<UInt16> = []
    private var recent: [UInt64] = []
    private var big = Data()
    private var generation = 0
    private var next = 1

    init(folder: URL) { self.folder = folder }

    private var manifest: URL { folder.appendingPathComponent("manifest.jsonl") }
    private func songFile(_ number: UInt16) -> URL { folder.appendingPathComponent("songs/\(number).bin") }
    private func indexFile(_ generation: Int) -> URL { folder.appendingPathComponent("index-\(generation).bin") }

    // MARK: Lecture

    private func load() {
        guard !loaded else { return }
        loaded = true
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent("songs"), withIntermediateDirectories: true)
        guard let data = try? Data(contentsOf: manifest) else { return }
        // App fermée au milieu d'une écriture : on termine la ligne, sinon la suivante serait perdue avec elle.
        if let last = data.last, last != 10, let file = try? FileHandle(forWritingTo: manifest) {
            _ = try? file.seekToEnd()
            try? file.write(contentsOf: Data([10]))
            try? file.close()
        }
        let decoder = JSONDecoder()
        for raw in data.split(separator: 10) {
            // Une ligne abîmée (app fermée pendant l'écriture) est ignorée, les autres restent.
            guard let line = try? decoder.decode(Line.self, from: Data(raw)) else { continue }
            if let next = line.next {
                self.next = max(self.next, next)
                generation = line.index ?? 0
            } else if let path = line.p {
                entries[line.n] = Entry(number: line.n, path: path, title: line.t ?? "", size: line.s ?? -1, thumbnail: line.i)
                if line.m != true { fresh.insert(line.n) }
            } else {
                entries[line.n] = nil
                fresh.remove(line.n)
            }
            next = max(next, Int(line.n) + 1)
        }
        if generation > 0 { big = (try? Data(contentsOf: indexFile(generation), options: .alwaysMapped)) ?? Data() }
        for number in fresh {
            guard let prints = Self.read(songFile(number)) else {
                entries[number] = nil
                continue
            }
            recent.append(contentsOf: prints)
        }
        fresh = fresh.filter { entries[$0] != nil }
        recent.sort()
    }

    func known() -> [Entry] {
        load()
        return Array(entries.values)
    }

    // MARK: Écriture

    /// Numéro du prochain morceau. Un numéro ne sert qu'une fois ; au bout de 65 000, on repart de zéro.
    func reserve() -> UInt16 {
        load()
        if next > 65_000 { reset() }
        defer { next += 1 }
        return UInt16(next)
    }

    /// Ajoute un morceau : il est reconnaissable dès maintenant, et gardé même si l'app se ferme.
    func add(_ entry: Entry, prints: [UInt64]) {
        load()
        for old in entries.values where old.path == entry.path { forget(old.number) }
        let data = prints.withUnsafeBufferPointer { Data(buffer: $0) }
        guard (try? data.write(to: songFile(entry.number), options: .atomic)) != nil else { return }
        append(Line(n: entry.number, p: entry.path, t: entry.title, s: entry.size, i: entry.thumbnail))
        entries[entry.number] = entry
        fresh.insert(entry.number)
        recent = Self.merged(recent, prints)
        if fresh.count >= 25 { compact() }
    }

    func forget(_ number: UInt16) {
        load()
        guard entries[number] != nil else { return }
        entries[number] = nil
        append(Line(n: number))
        if fresh.remove(number) != nil { try? FileManager.default.removeItem(at: songFile(number)) }
    }

    private func reset() {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent("songs"), withIntermediateDirectories: true)
        entries = [:]
        fresh = []
        recent = []
        big = Data()
        generation = 0
        next = 1
    }

    private func append(_ line: Line) {
        guard var data = try? JSONEncoder().encode(line) else { return }
        data.append(10)
        if let file = try? FileHandle(forWritingTo: manifest) {
            _ = try? file.seekToEnd()
            try? file.write(contentsOf: data)
            try? file.close()
        } else {
            try? data.write(to: manifest)
        }
    }

    /// Réunit la grande liste et les derniers morceaux dans un nouveau fichier, par petits blocs (peu de mémoire).
    /// Le manifeste n'est remplacé qu'à la fin : une coupure au milieu laisse l'ancienne version intacte.
    func compact() {
        load()
        guard !fresh.isEmpty else { return }
        let target = indexFile(generation + 1)
        FileManager.default.createFile(atPath: target.path, contents: nil)
        guard let file = try? FileHandle(forWritingTo: target) else { return }
        var block: [UInt64] = []
        block.reserveCapacity(1 << 15)
        var complete = true
        func write(_ value: UInt64) {
            guard entries[UInt16((value >> 16) & 0xFFFF)] != nil else { return }
            block.append(value)
            if block.count == 1 << 15 { flush() }
        }
        func flush() {
            let data = block.withUnsafeBufferPointer { Data(buffer: $0) }
            if (try? file.write(contentsOf: data)) == nil { complete = false }
            block.removeAll(keepingCapacity: true)
        }
        big.withUnsafeBytes { raw in
            let old = raw.bindMemory(to: UInt64.self)
            var i = 0, j = 0
            while i < old.count || j < recent.count {
                if j == recent.count || (i < old.count && old[i] <= recent[j]) {
                    write(old[i])
                    i += 1
                } else {
                    write(recent[j])
                    j += 1
                }
            }
        }
        flush()
        try? file.close()
        guard complete, let mapped = try? Data(contentsOf: target, options: .alwaysMapped) else {
            // Plus de place sur le téléphone : on garde l'ancienne version.
            try? FileManager.default.removeItem(at: target)
            return
        }
        let encoder = JSONEncoder()
        var text = Data()
        let lines = [Line(next: next, index: generation + 1)]
            + entries.values.map { Line(n: $0.number, p: $0.path, t: $0.title, s: $0.size, i: $0.thumbnail, m: true) }
        for line in lines {
            guard let data = try? encoder.encode(line) else { continue }
            text.append(data)
            text.append(10)
        }
        guard (try? text.write(to: manifest, options: .atomic)) != nil else {
            try? FileManager.default.removeItem(at: target)
            return
        }
        let old = generation
        generation += 1
        big = mapped
        for number in fresh { try? FileManager.default.removeItem(at: songFile(number)) }
        fresh = []
        recent = []
        if old > 0 { try? FileManager.default.removeItem(at: indexFile(old)) }
    }

    private static func read(_ url: URL) -> [UInt64]? {
        guard let data = try? Data(contentsOf: url), data.count % 8 == 0 else { return nil }
        return [UInt64](unsafeUninitializedCapacity: data.count / 8) { buffer, count in
            _ = data.copyBytes(to: UnsafeMutableRawBufferPointer(buffer))
            count = data.count / 8
        }
    }

    /// Fusion de deux listes triées.
    private static func merged(_ a: [UInt64], _ b: [UInt64]) -> [UInt64] {
        var out: [UInt64] = []
        out.reserveCapacity(a.count + b.count)
        var i = 0, j = 0
        while i < a.count, j < b.count {
            if a[i] <= b[j] { out.append(a[i]); i += 1 } else { out.append(b[j]); j += 1 }
        }
        out.append(contentsOf: a[i...])
        out.append(contentsOf: b[j...])
        return out
    }

    // MARK: Recherche

    /// Cherche un extrait (mono 16 kHz) parmi les morceaux déjà écoutés.
    func find(_ samples: [Float]) -> Found? {
        load()
        guard !entries.isEmpty else { return nil }
        let hit = big.withUnsafeBytes { raw in
            recent.withUnsafeBufferPointer { last in
                Fingerprint.search(samples, in: [raw.bindMemory(to: UInt64.self), last], alive: { entries[$0] != nil })
            }
        }
        guard let hit, let entry = entries[hit.number] else { return nil }
        return Found(entry: entry, score: hit.score, position: Double(hit.offset) * Fingerprint.frameSeconds)
    }
}
