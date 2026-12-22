import Foundation

// Exercise publication on disk. Only the temporary directory is ever modified.
func verifyBatch(_ input: Data) throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    let dest = root.appendingPathComponent("out", isDirectory: true)
    let cache = root.appendingPathComponent("cache", isDirectory: true)
    let original = root.appendingPathComponent("A/photo.JPG")
    let other = root.appendingPathComponent("B/photo.JPG")
    let broken = root.appendingPathComponent("truncated.JPG")
    for url in [original, other] {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try input.write(to: url)
    }
    try input.prefix(12).write(to: broken)
    let edits = [other: Overrides(ev: -3)]
    func batch() -> Batch {
        Batch(Recipe(mode: .highlight), output: dest, cache: cache, edits: edits)
    }
    let selection = Selection.scan([other, original, original, broken])
    let canceled = batch()
    canceled.cancel()
    let aborted = try canceled.run(selection) { _,_,_ in preconditionFailure() }
    precondition(aborted.code == 130 && aborted.remaining == 3 && !fm.fileExists(atPath: dest.path))

    let first = try batch().run(selection) { _,_,_ in }
    precondition(first.count(.created) == 2 && first.count(.format) == 1)
    let a = dest.appendingPathComponent("photo_HDR_Highlight.jpg")
    let b = dest.appendingPathComponent("photo_HDR_Highlight_2.jpg")
    let bytes = try Data(contentsOf: a)
    let adjusted = try Data(contentsOf: b)
    precondition(bytes != adjusted)
    let cached = try batch().run(selection) { _,_,_ in }
    precondition(cached.count(.cached) == 2)

    // A damaged receipt must never suppress export or clobber another file.
    let receipts = try fm.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)
    precondition(receipts.count == 2)
    try Data([0xff]).write(to: receipts[0])
    try Data(repeating: 0x41, count: 1024).write(to: receipts[1])
    let reused = try batch().run(selection) { _,_,_ in }
    precondition(reused.count(.existing) == 2)
    let replacement = Data("different file".utf8)
    try replacement.write(to: a)
    let repaired = try batch().run(Selection.scan([original])) { _,_,_ in }
    precondition(repaired.count(.created) == 1)
    let recovered = try Data(contentsOf: dest.appendingPathComponent("photo_HDR_Highlight_3.jpg"))
    let untouched = try Data(contentsOf: a)
    let source = try Data(contentsOf: original)
    precondition(recovered == bytes && untouched == replacement && source == input)
    let names = try fm.contentsOfDirectory(atPath: dest.path)
    precondition(names.count == 3 && !names.contains { $0.hasPrefix(".sigma-") })
    print("Verified cancellation, mixed inputs, identical names, invalid receipts and no overwrite.")
}
