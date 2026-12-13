import CoreML
import CryptoKit
import Foundation

/// On-device candidate reranking with VimeML vimeml-tiny-zh-v1
/// (20M-parameter Chinese LM, INT8 Core ML, GPL-3.0, from
/// huggingface.co/Voltline/vimeml-tiny-zh-v1). The dictionary
/// engine still produces the candidates; this only reorders the
/// head of the list by log P(candidate | left context), the
/// usage the model was released for. It never adds or removes
/// candidates, and every failure path leaves the list untouched.
///
/// The 21MB model package is not in the IPA: it downloads once
/// from jtcdm.xyz/shuangpin/ on first use (needs Full Access,
/// like cloud candidates), is SHA-256 checked, compiled with
/// MLModel.compileModel, and cached in the extension container.
/// The kvsequence variant scores a batch of continuations in one
/// call: prefill the shared BOS+context prefix once, then one
/// batched call returns per-token log-probs for up to 16
/// candidates.
final class VimeMLReranker: NSObject, URLSessionDownloadDelegate {
    static let shared = VimeMLReranker()

    enum ModelState: Equatable {
        case notDownloaded
        case downloading(Double)
        case installing
        case ready
        case failed(String)
    }

    /// Current model state for the settings panel button.
    /// Updated on the main queue; onStateChange fires there too.
    private(set) var state: ModelState = .notDownloaded
    var onStateChange: ((ModelState) -> Void)?

    private func setState(_ new: ModelState) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.state = new
            self.onStateChange?(new)
        }
    }

    /// Guarded by downloadTaskLock: written on the reranker
    /// queue, read/cancelled from downloadModel() on the
    /// caller's thread.
    private var activeDownloadTask: URLSessionDownloadTask?
    private let downloadTaskLock = NSLock()
    private func setActiveDownloadTask(
        _ task: URLSessionDownloadTask?
    ) {
        downloadTaskLock.lock()
        activeDownloadTask = task
        downloadTaskLock.unlock()
    }
    private func takeActiveDownloadTask() -> URLSessionDownloadTask? {
        downloadTaskLock.lock()
        defer { downloadTaskLock.unlock() }
        let task = activeDownloadTask
        activeDownloadTask = nil
        return task
    }

    /// Manual download from the settings panel: clears any
    /// failure backoff and loads (downloading first if needed).
    /// If an earlier automatic download is stuck (interrupted
    /// by the keyboard being dismissed, its completion never
    /// fired), cancel it first: the serial queue is blocked
    /// behind it, so a plain retry would queue forever and
    /// the button looked dead.
    func downloadModel() {
        if let task = takeActiveDownloadTask() {
            task.cancel()
            DownloadBox.shared.finish(
                .failure(CocoaError(.userCancelled)))
        }
        queue.async { [weak self] in
            guard let self else { return }
            self.loadFailedUntil = .distantPast
            _ = self.ensureLoaded()
        }
    }

    /// Whether the compiled model is already on disk.
    var isInstalled: Bool {
        let dir = cacheDirectory
        return FileManager.default.fileExists(
            atPath: dir.appendingPathComponent("model.mlmodelc").path)
            && FileManager.default.fileExists(
                atPath: dir.appendingPathComponent(
                    "vimeml-vocab.txt").path)
    }

    func refreshState() {
        if model != nil { setState(.ready) }
        else if isInstalled { setState(.ready) }
        else if case .downloading = state { }
        else if case .installing = state { }
        else { setState(.notDownloaded) }
    }

    private static let packageURL = URL(
        string: "https://model.jtcdm.xyz/vimeml-zh-v1-kvsequence.zip")!
    private static let packageSHA256 =
        "547beb908ed3dd676195692c041b28de7488ea1794f85c955231a2d66d639b27"
    private static let bosID: Int32 = 2
    /// Model context is 128 tokens; left context is capped well
    /// below that so candidate suffixes always fit.
    private static let maxContextTokens = 96
    private static let maxSuffixTokens = 32

    private let queue = DispatchQueue(
        label: "shuangpin.vimeml", qos: .userInitiated)
    private var model: MLModel?
    /// KV cache of the last prefilled context prefix. While
    /// composing one sentence the committed context does not
    /// change between reranks, so re-prefilling it every time
    /// was pure repeated CPU (heat). Queue only.
    private var cachedPrefill: (tokens: [Int32], key: MLMultiArray,
                                value: MLMultiArray)?
    private var tokenizer: VimeMLTokenizer?
    private var loading = false
    /// Failure backoff, persisted so a process restart (the
    /// extension is killed and relaunched often) does not
    /// retry a failing download on every launch.
    private var loadFailedUntil: Date {
        get {
            Date(timeIntervalSince1970: UserDefaults.standard
                .double(forKey: "vimeml_load_failed_until"))
        }
        set {
            UserDefaults.standard.set(
                newValue.timeIntervalSince1970,
                forKey: "vimeml_load_failed_until")
        }
    }

    private override init() { super.init() }

    /// Score candidates against the left context. Completion runs
    /// on the main queue with per-candidate log-probability sums
    /// (nil entries: not scored, caller keeps their slots), or
    /// nil overall when the model is unavailable. Never blocks
    /// the caller: download/compile/inference all run on `queue`.
    func score(context: String, candidates: [String],
               completion: @escaping ([Double?]?) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let scores = self.scoreLocked(context: context,
                                          candidates: candidates)
            DispatchQueue.main.async { completion(scores) }
        }
    }

    /// Drop the loaded model and tokenizer (settings off, memory
    /// warning). The compiled model stays on disk; next use
    /// reloads it.
    func release() {
        queue.async { [weak self] in
            self?.model = nil
            self?.cachedPrefill = nil
            self?.tokenizer = nil
        }
    }

    // MARK: - Scoring (queue only)

    private func scoreLocked(context: String,
                             candidates: [String]) -> [Double?]? {
        guard ensureLoaded(), let model, let tokenizer else {
            return nil
        }
        let perfT0 = CFAbsoluteTimeGetCurrent()
        defer { PerfLog.record(&PerfLog.rerank, perfT0) }

        // Joint encoding, as the official scorer: encode
        // context+candidate, take the token prefix common to all
        // candidates as shared, score only the suffix tokens.
        let contextTokens = tokenizer.encode(context)
        var suffixes: [[Int32]] = []
        var sharedCount = Int.max
        for candidate in candidates {
            let joint = tokenizer.encode(context + candidate)
            // The candidate must add at least one token; if the
            // joint encoding merges it entirely into the context
            // tail there is nothing to score.
            guard joint.count > contextTokens.count else {
                suffixes.append([])
                continue
            }
            var common = 0
            while common < min(joint.count, contextTokens.count),
                  joint[common] == contextTokens[common] {
                common += 1
            }
            sharedCount = min(sharedCount, common)
            suffixes.append(joint.map(Int32.init))
        }
        guard sharedCount != Int.max else { return nil }
        // Shared prefix = BOS + common tokens, capped from the
        // left so the whole sequence stays inside 128 tokens.
        var prefix = [Self.bosID]
            + contextTokens.prefix(sharedCount).map(Int32.init)
        if prefix.count > Self.maxContextTokens {
            prefix = [Self.bosID]
                + Array(prefix.suffix(Self.maxContextTokens - 1))
        }
        let prefixCount = prefix.count
        // Suffix per candidate = joint tokens past the common
        // prefix. When the prefix was left-truncated the suffix
        // is unchanged; only the conditioning context shrinks.
        var rows: [(index: Int, suffix: [Int32])] = []
        for (index, joint) in suffixes.enumerated()
        where !joint.isEmpty {
            let suffix = Array(joint.dropFirst(sharedCount))
            guard !suffix.isEmpty,
                  suffix.count <= Self.maxSuffixTokens,
                  prefixCount + suffix.count <= 128 else { continue }
            rows.append((index, suffix))
        }
        guard !rows.isEmpty else { return nil }

        do {
            // Prefill the shared prefix without its last token;
            // the scoring call feeds [last prefix token] +
            // suffix[:-1] and reads log P(suffix) per position.
            var cache: (key: MLMultiArray, value: MLMultiArray)?
            if prefixCount > 1 {
                let prefillTokens = Array(prefix.dropLast())
                if let hit = cachedPrefill,
                   hit.tokens == prefillTokens {
                    cache = (hit.key, hit.value)
                } else {
                    cache = try prefill(model: model,
                                        tokens: prefillTokens)
                    if let cache {
                        cachedPrefill = (prefillTokens, cache.key,
                                         cache.value)
                    }
                }
            }
            let batch = rows.count
            let width = rows.map(\.suffix.count).max() ?? 0
            let inputIDs = try MLMultiArray(
                shape: [batch, width].map { NSNumber(value: $0) }, dataType: .int32)
            let targets = try MLMultiArray(
                shape: [batch, width].map { NSNumber(value: $0) }, dataType: .int32)
            let position = try MLMultiArray(
                shape: [batch].map { NSNumber(value: $0) }, dataType: .int32)
            for (row, item) in rows.enumerated() {
                let fed = [prefix[prefixCount - 1]]
                    + item.suffix.dropLast()
                for t in 0..<width {
                    inputIDs[[row, t] as [NSNumber]] =
                        NSNumber(value: t < fed.count ? fed[t] : 0)
                    targets[[row, t] as [NSNumber]] = NSNumber(
                        value: t < item.suffix.count
                            ? item.suffix[t] : 0)
                }
                position[[row] as [NSNumber]] =
                    NSNumber(value: prefixCount - 1)
            }
            let slots = max(prefixCount - 1, 1)
            let keyCache = try cacheArray(
                from: cache?.key, batch: batch, slots: slots)
            let valueCache = try cacheArray(
                from: cache?.value, batch: batch, slots: slots)
            let provider = try MLDictionaryFeatureProvider(dictionary: [
                "input_ids": MLFeatureValue(multiArray: inputIDs),
                "targets": MLFeatureValue(multiArray: targets),
                "position": MLFeatureValue(multiArray: position),
                "key_cache": MLFeatureValue(multiArray: keyCache),
                "value_cache": MLFeatureValue(multiArray: valueCache),
            ])
            let output = try model.prediction(from: provider)
            guard let logprobs = output
                .featureValue(for: "target_logprobs")?.multiArrayValue
            else { return nil }
            var scores = [Double?](repeating: nil,
                                    count: candidates.count)
            for (row, item) in rows.enumerated() {
                var sum = 0.0
                for t in 0..<item.suffix.count {
                    sum += logprobs[[row, t] as [NSNumber]].doubleValue
                }
                scores[item.index] = sum
            }
            return scores
        } catch {
            return nil
        }
    }

    /// Run the prefix through the model once and return its KV
    /// cache as (key, value) shaped (9, 1, 6, T, 64).
    private func prefill(
        model: MLModel, tokens: [Int32]
    ) throws -> (key: MLMultiArray, value: MLMultiArray) {
        let width = tokens.count
        let inputIDs = try MLMultiArray(
            shape: [1, width].map { NSNumber(value: $0) }, dataType: .int32)
        let targets = try MLMultiArray(
            shape: [1, width].map { NSNumber(value: $0) }, dataType: .int32)
        for t in 0..<width {
            inputIDs[[0, t] as [NSNumber]] =
                NSNumber(value: tokens[t])
            targets[[0, t] as [NSNumber]] = 0
        }
        let position = try MLMultiArray(
            shape: [1].map { NSNumber(value: $0) }, dataType: .int32)
        position[[0] as [NSNumber]] = 0
        let emptyKey = try MLMultiArray(
            shape: [9, 1, 6, 1, 64].map { NSNumber(value: $0) }, dataType: .float32)
        let emptyValue = try MLMultiArray(
            shape: [9, 1, 6, 1, 64].map { NSNumber(value: $0) }, dataType: .float32)
        let provider = try MLDictionaryFeatureProvider(dictionary: [
            "input_ids": MLFeatureValue(multiArray: inputIDs),
            "targets": MLFeatureValue(multiArray: targets),
            "position": MLFeatureValue(multiArray: position),
            "key_cache": MLFeatureValue(multiArray: emptyKey),
            "value_cache": MLFeatureValue(multiArray: emptyValue),
        ])
        let output = try model.prediction(from: provider)
        guard let key = output.featureValue(for: "new_key")?
                .multiArrayValue,
              let value = output.featureValue(for: "new_value")?
                .multiArrayValue
        else { throw CocoaError(.featureUnsupported) }
        return (key, value)
    }

    /// Expand a prefill cache (9, 1, 6, T, 64) to the scoring
    /// batch (9, B, 6, slots, 64), zero-filled. With no prefill
    /// (prefix is just BOS) the cache is all zeros, which the
    /// model masks out at position 0.
    private func cacheArray(
        from source: MLMultiArray?, batch: Int, slots: Int
    ) throws -> MLMultiArray {
        let result = try MLMultiArray(
            shape: [9, batch, 6, slots, 64].map { NSNumber(value: $0) },
            dataType: .float32)
        guard let source else { return result }
        let src = source.dataPointer.bindMemory(
            to: Float.self, capacity: source.count)
        let dst = result.dataPointer.bindMemory(
            to: Float.self, capacity: result.count)
        let filled = min(slots, source.shape[3].intValue)
        for layer in 0..<9 {
            for head in 0..<6 {
                let srcBase = ((layer * 6) + head)
                    * source.shape[3].intValue * 64
                for row in 0..<batch {
                    let dstBase = (((layer * batch + row) * 6 + head)
                        * slots) * 64
                    dst.advanced(by: dstBase).update(
                        from: src.advanced(by: srcBase),
                        count: filled * 64)
                }
            }
        }
        return result
    }

    // MARK: - Download / load (queue only)

    private var cacheDirectory: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("vimeml", isDirectory: true)
    }

    private func ensureLoaded() -> Bool {
        if model != nil, tokenizer != nil { return true }
        if loading || Date() < loadFailedUntil { return false }
        loading = true
        defer { loading = false }
        do {
            let dir = cacheDirectory
            try FileManager.default.createDirectory(
                at: dir, withIntermediateDirectories: true)
            let compiled = dir.appendingPathComponent("model.mlmodelc")
            let vocab = dir.appendingPathComponent("vimeml-vocab.txt")
            if !FileManager.default.fileExists(atPath: compiled.path)
                || !FileManager.default.fileExists(atPath: vocab.path) {
                try downloadAndInstall(into: dir)
            }
            let config = MLModelConfiguration()
            config.computeUnits = .cpuAndNeuralEngine
            model = try MLModel(contentsOf: compiled,
                                configuration: config)
            tokenizer = try VimeMLTokenizer(vocabURL: vocab)
            setState(.ready)
            return true
        } catch {
            // Silent backoff, same as cloud candidates: a dead
            // network or a corrupt cache must not retry per key.
            // The error text goes to the panel button so a
            // failure is diagnosable instead of a bare label.
            model = nil
            cachedPrefill = nil
            tokenizer = nil
            loadFailedUntil = Date().addingTimeInterval(300)
            setState(.failed(String(describing: error)))
            return false
        }
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        setState(.downloading(
            Double(totalBytesWritten)
                / Double(totalBytesExpectedToWrite)))
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // The system deletes `location` when this returns, so
        // move it into our cache directory synchronously and
        // hand back the path. Reading the whole 23MB package
        // into memory here (and again at hash/extract time)
        // was a needless extension memory peak.
        do {
            let dir = cacheDirectory
            try FileManager.default.createDirectory(
                at: dir, withIntermediateDirectories: true)
            let target = dir.appendingPathComponent("package.zip")
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: location, to: target)
            DownloadBox.shared.finish(.success(target))
        } catch {
            DownloadBox.shared.finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        if let error {
            DownloadBox.shared.finish(.failure(error))
        }
    }

    /// SHA-256 of a file in 1MB chunks, never whole-file.
    private static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = handle.readData(ofLength: 1 << 20)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize()
            .map { String(format: "%02x", $0) }.joined()
    }

    private func downloadAndInstall(into dir: URL) throws {
        setState(.downloading(0))
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<URL, Error>?
        // Bridge the delegate callbacks into this blocking call;
        // it already runs on the reranker's serial queue.
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 120
        let session = URLSession(configuration: config,
                                 delegate: self, delegateQueue: nil)
        let task = session.downloadTask(with: Self.packageURL)
        setActiveDownloadTask(task)
        // Poll-free wait: delegate resumes via the box below.
        DownloadBox.shared.install { outcome in
            result = outcome
            semaphore.signal()
        }
        task.resume()
        // Bounded wait: a stuck download must not block the
        // serial queue (and every later retry) forever.
        if semaphore.wait(timeout: .now() + 130) == .timedOut {
            task.cancel()
            _ = takeActiveDownloadTask()
            session.invalidateAndCancel()
            throw CocoaError(.fileReadUnknown)
        }
        _ = takeActiveDownloadTask()
        session.invalidateAndCancel()
        let zipURL = try result!.get()
        setState(.installing)
        defer { try? FileManager.default.removeItem(at: zipURL) }
        guard try Self.sha256Hex(ofFileAt: zipURL)
                == Self.packageSHA256 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let staging = dir.appendingPathComponent("staging")
        try? FileManager.default.removeItem(at: staging)
        try FileManager.default.createDirectory(
            at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        try ZipArchive.extract(zipURL, to: staging)
        let package = staging.appendingPathComponent("model.mlpackage")
        let compiled = try MLModel.compileModel(at: package)
        let target = dir.appendingPathComponent("model.mlmodelc")
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: compiled, to: target)
        let vocabSource = staging
            .appendingPathComponent("vimeml-vocab.txt")
        let vocabTarget = dir.appendingPathComponent("vimeml-vocab.txt")
        try? FileManager.default.removeItem(at: vocabTarget)
        try FileManager.default.moveItem(at: vocabSource,
                                         to: vocabTarget)
    }
}

/// One-shot result box bridging URLSession delegate callbacks
/// to the blocking download call on the reranker queue.
private final class DownloadBox {
    static let shared = DownloadBox()
    private var handler: ((Result<URL, Error>) -> Void)?
    private let lock = NSLock()
    func install(_ handler: @escaping (Result<URL, Error>) -> Void) {
        lock.lock(); self.handler = handler; lock.unlock()
    }
    func finish(_ result: Result<URL, Error>) {
        lock.lock()
        let handler = self.handler
        self.handler = nil
        lock.unlock()
        handler?(result)
    }
}

/// SentencePiece Unigram tokenizer for the VimeML vocabulary:
/// space becomes U+2581, Viterbi over unicode scalars with the
/// piece scores, byte fallback (ids 8+byte) for scalars no piece
/// covers. Mirrors tools/vimeml_tokenizer_check.py, which is
/// verified against the official sentencepiece encoding.
struct VimeMLTokenizer {
    private var byFirstScalar: [Unicode.Scalar:
        [(piece: [Unicode.Scalar], score: Float, id: Int)]] = [:]
    private var minScore: Float = 0

    init(vocabURL: URL) throws {
        let text = try String(contentsOf: vocabURL, encoding: .utf8)
        var id = 0
        for line in text.split(separator: "\n",
                               omittingEmptySubsequences: true) {
            defer { id += 1 }
            let fields = line.split(separator: "\t",
                                    maxSplits: 2,
                                    omittingEmptySubsequences: false)
            guard fields.count == 3,
                  let bits = UInt32(fields[0], radix: 16),
                  let type = Int(fields[1]) else { continue }
            let score = Float(bitPattern: bits)
            minScore = min(minScore, score)
            // Type 0 = normal piece; byte/unknown/control pieces
            // never enter the lattice.
            guard type == 0 else { continue }
            let piece = Self.unescape(String(fields[2]))
            let scalars = Array(piece.unicodeScalars)
            guard let first = scalars.first else { continue }
            byFirstScalar[first, default: []].append(
                (scalars, score, id))
        }
        guard id == 12288 else { throw CocoaError(.fileReadCorruptFile) }
    }

    private static func unescape(_ s: String) -> String {
        var out = ""
        var iterator = s.makeIterator()
        while let ch = iterator.next() {
            if ch == "\\", let next = iterator.next() {
                switch next {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "r": out.append("\r")
                default: out.append(next)
                }
            } else {
                out.append(ch)
            }
        }
        return out
    }

    func encode(_ text: String) -> [Int] {
        let scalars = Array(
            text.replacingOccurrences(of: " ", with: "\u{2581}")
                .unicodeScalars)
        let n = scalars.count
        guard n > 0 else { return [] }
        // best[i] = (score, previous index, token ids) for the
        // prefix scalars[..<i].
        var bestScore = [Float](repeating: -.infinity, count: n + 1)
        var bestPrev = [Int](repeating: -1, count: n + 1)
        var bestIDs = [[Int]](repeating: [], count: n + 1)
        bestScore[0] = 0
        for i in 0..<n where bestScore[i] > -.infinity {
            var matchedSingle = false
            for entry in byFirstScalar[scalars[i]] ?? [] {
                let length = entry.piece.count
                guard i + length <= n,
                      Array(scalars[i..<(i + length)]) == entry.piece
                else { continue }
                if length == 1 { matchedSingle = true }
                let candidate = bestScore[i] + entry.score
                if candidate > bestScore[i + length] {
                    bestScore[i + length] = candidate
                    bestPrev[i + length] = i
                    bestIDs[i + length] = [entry.id]
                }
            }
            if !matchedSingle {
                // Byte fallback with the SentencePiece unknown
                // penalty (min piece score - 10).
                let bytes = Array(String(scalars[i]).utf8)
                let candidate = bestScore[i] + minScore - 10
                if candidate > bestScore[i + 1] {
                    bestScore[i + 1] = candidate
                    bestPrev[i + 1] = i
                    bestIDs[i + 1] = bytes.map { 8 + Int($0) }
                }
            }
        }
        var out: [Int] = []
        var i = n
        while i > 0 {
            out = bestIDs[i] + out
            i = bestPrev[i]
        }
        return out
    }
}

/// Minimal read-only ZIP extractor for the model package, so
/// no third-party dependency is needed. The package is stored
/// uncompressed (the weights do not compress), so only stored
/// entries are supported; anything else is rejected.
enum ZipArchive {
    static func extract(_ zipURL: URL, to directory: URL) throws {
        let data = try Data(contentsOf: zipURL,
                            options: .alwaysMapped)
        var offset = 0
        while offset + 30 <= data.count {
            let signature = data.readUInt32(at: offset)
            if signature == 0x0201_4b50 || signature == 0x0605_4b50 {
                break  // central directory / end record
            }
            guard signature == 0x0403_4b50 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let method = data.readUInt16(at: offset + 8)
            let size = Int(data.readUInt32(at: offset + 18))
            let nameLength = Int(data.readUInt16(at: offset + 26))
            let extraLength = Int(data.readUInt16(at: offset + 28))
            let nameStart = offset + 30
            let name = String(
                decoding: data[nameStart..<(nameStart + nameLength)],
                as: UTF8.self)
            let bodyStart = nameStart + nameLength + extraLength
            let body = data[bodyStart..<(bodyStart + size)]
            offset = bodyStart + size
            // Reject path traversal; our package has none.
            guard !name.contains(".."), !name.hasPrefix("/") else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if name.hasSuffix("/") { continue }
            guard method == 0 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let target = directory.appendingPathComponent(name)
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try body.write(to: target)
        }
    }
}

private extension Data {
    func readUInt16(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | UInt16(self[offset + 1]) << 8
    }
    func readUInt32(at offset: Int) -> UInt32 {
        UInt32(readUInt16(at: offset))
            | UInt32(readUInt16(at: offset + 2)) << 16
    }
}
