import Compression
import Foundation

// MARK: - CSO / ZSO → ISO

/// Image PSP compressée par blocs (CSO v1 en Deflate, CSO v2 en Deflate ou LZ4, ZSO en LZ4).
/// Rétrova la remet en ISO (fichier temporaire) avant de la recompresser en CHD, bien plus efficace.
enum CSODecoder {
    enum DecodeError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    struct Header {
        let isZSO: Bool
        let version: UInt8
        let totalBytes: UInt64
        let blockSize: Int
        let align: UInt8
        var blockCount: Int { Int((totalBytes + UInt64(blockSize) - 1) / UInt64(blockSize)) }
    }

    /// En-tête de 24 octets : « CISO » / « ZISO », taille d'en-tête, taille du jeu, taille de bloc, version, alignement
    static func header(of file: URL) throws -> Header {
        guard let handle = try? FileHandle(forReadingFrom: file) else { throw DecodeError.message("fichier illisible") }
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 24), data.count == 24 else { throw DecodeError.message("en-tête CSO incomplet") }
        let magic = String(decoding: data.prefix(4), as: UTF8.self)
        guard magic == "CISO" || magic == "ZISO" else { throw DecodeError.message("ce n'est pas un fichier CSO") }
        let total = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self) }.littleEndian
        let block = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 16, as: UInt32.self) }.littleEndian
        guard total > 0, block >= 2048, block <= 1 << 24, block % 2048 == 0 else { throw DecodeError.message("en-tête CSO invalide") }
        return Header(isZSO: magic == "ZISO", version: data[20], totalBytes: total, blockSize: Int(block), align: data[21])
    }

    /// Taille du jeu une fois décompressé (pour vérifier la place libre avant la conversion)
    static func uncompressedSize(of file: URL) -> Int64? {
        (try? header(of: file)).map { Int64($0.totalBytes) }
    }

    /// Décompresse `file` en ISO dans `output`. `onProgress` reçoit l'avancement (0…1).
    static func decode(_ file: URL, to output: URL, onProgress: (Double) -> Void) throws {
        let h = try header(of: file)
        guard let input = try? FileHandle(forReadingFrom: file) else { throw DecodeError.message("fichier illisible") }
        defer { try? input.close() }
        FileManager.default.createFile(atPath: output.path, contents: nil)
        guard let out = try? FileHandle(forWritingTo: output) else { throw DecodeError.message("écriture de l'ISO temporaire impossible") }
        defer { try? out.close() }

        // Index : une entrée de 32 bits par bloc, plus une pour la fin du dernier
        try input.seek(toOffset: 24)
        let indexBytes = (h.blockCount + 1) * 4
        guard let indexData = try input.read(upToCount: indexBytes), indexData.count == indexBytes else {
            throw DecodeError.message("index CSO incomplet")
        }
        let index: [UInt32] = indexData.withUnsafeBytes { raw in
            (0...h.blockCount).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self).littleEndian }
        }

        var plain = [UInt8](repeating: 0, count: h.blockSize)
        var written: UInt64 = 0
        for i in 0..<h.blockCount {
            let flag = index[i] & 0x8000_0000 != 0
            let start = UInt64(index[i] & 0x7FFF_FFFF) << h.align
            let end = UInt64(index[i + 1] & 0x7FFF_FFFF) << h.align
            guard end >= start else { throw DecodeError.message("index CSO incohérent (bloc \(i))") }
            let expected = Int(min(UInt64(h.blockSize), h.totalBytes - written))

            try input.seek(toOffset: start)
            guard let block = try input.read(upToCount: Int(end - start)) else { throw DecodeError.message("lecture du bloc \(i) impossible") }

            // Bloc stocké tel quel, ou compressé (Deflate brut / LZ4 brut selon le format)
            let stored: Bool
            var algorithm = COMPRESSION_ZLIB      // Deflate brut (RFC 1951), celui du CSO v1
            if h.isZSO {
                stored = flag; algorithm = COMPRESSION_LZ4_RAW
            } else if h.version >= 2 {
                stored = block.count >= h.blockSize
                if flag { algorithm = COMPRESSION_LZ4_RAW }
            } else {
                stored = flag
            }

            if stored {
                guard block.count >= expected else { throw DecodeError.message("bloc \(i) tronqué") }
                try out.write(contentsOf: block.prefix(expected))
            } else {
                let produced = block.withUnsafeBytes { src -> Int in
                    plain.withUnsafeMutableBytes { dst in
                        compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, expected,
                                                  src.bindMemory(to: UInt8.self).baseAddress!, block.count, nil, algorithm)
                    }
                }
                guard produced == expected else { throw DecodeError.message("bloc \(i) illisible (fichier CSO abîmé ?)") }
                try out.write(contentsOf: Data(plain.prefix(expected)))
            }
            written += UInt64(expected)
            if i % 256 == 0 { onProgress(Double(written) / Double(h.totalBytes)) }
        }
        guard written == h.totalBytes else { throw DecodeError.message("taille finale inattendue") }
        onProgress(1)
    }
}
