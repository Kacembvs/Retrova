// Rétrova — extracteur ZIP minimal (zlib), en flux : supporte les gros fichiers .bin.
#import "RetrovaZip.h"
#include <zlib.h>
#include <stdio.h>

static uint16_t rd16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t rd32(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24); }
static uint64_t rd64(const uint8_t *p) { return (uint64_t)rd32(p) | ((uint64_t)rd32(p + 4) << 32); }

#define FAIL(msg) do { if (error) *error = (msg); goto done; } while (0)

static BOOL safeRelativePath(NSString *name)
{
    if (name.length == 0 || [name hasPrefix:@"/"]) return NO;
    for (NSString *part in [name componentsSeparatedByString:@"/"])
        if ([part isEqualToString:@".."]) return NO;
    // Fichiers parasites de macOS
    if ([name hasPrefix:@"__MACOSX/"] || [name.lastPathComponent hasPrefix:@"._"]) return NO;
    return YES;
}

static BOOL extractEntry(FILE *zip, uint64_t localOffset, uint16_t method, uint64_t compSize,
                         uint64_t uncompSize, NSString *destPath, NSString **error)
{
    uint8_t lh[30];
    if (fseeko(zip, (off_t)localOffset, SEEK_SET) != 0 || fread(lh, 1, 30, zip) != 30 || rd32(lh) != 0x04034b50) {
        if (error) *error = @"En-tête local invalide dans le zip.";
        return NO;
    }
    off_t dataStart = (off_t)localOffset + 30 + rd16(lh + 26) + rd16(lh + 28);
    if (fseeko(zip, dataStart, SEEK_SET) != 0) { if (error) *error = @"Lecture du zip impossible."; return NO; }

    [[NSFileManager defaultManager] createDirectoryAtPath:destPath.stringByDeletingLastPathComponent
                              withIntermediateDirectories:YES attributes:nil error:nil];
    FILE *out = fopen(destPath.fileSystemRepresentation, "wb");
    if (!out) { if (error) *error = [NSString stringWithFormat:@"Impossible de créer %@.", destPath.lastPathComponent]; return NO; }

    const size_t chunk = 1 << 18;
    uint8_t *inBuf = malloc(chunk), *outBuf = malloc(chunk);
    BOOL ok = YES;
    uint64_t remaining = compSize;

    if (method == 0) {
        while (remaining > 0 && ok) {
            size_t n = (size_t)MIN((uint64_t)chunk, remaining);
            if (fread(inBuf, 1, n, zip) != n || fwrite(inBuf, 1, n, out) != n) ok = NO;
            remaining -= n;
        }
    } else if (method == 8) {
        z_stream zs;
        memset(&zs, 0, sizeof(zs));
        if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) ok = NO;
        int zr = Z_OK;
        while (ok && zr != Z_STREAM_END) {
            if (zs.avail_in == 0) {
                if (remaining == 0) { ok = NO; break; }
                size_t n = (size_t)MIN((uint64_t)chunk, remaining);
                if (fread(inBuf, 1, n, zip) != n) { ok = NO; break; }
                remaining -= n;
                zs.next_in = inBuf;
                zs.avail_in = (uInt)n;
            }
            zs.next_out = outBuf;
            zs.avail_out = (uInt)chunk;
            zr = inflate(&zs, Z_NO_FLUSH);
            if (zr != Z_OK && zr != Z_STREAM_END) { ok = NO; break; }
            size_t produced = chunk - zs.avail_out;
            if (produced && fwrite(outBuf, 1, produced, out) != produced) { ok = NO; break; }
        }
        inflateEnd(&zs);
    } else {
        ok = NO;
        if (error) *error = [NSString stringWithFormat:@"Méthode de compression %u non prise en charge (utilise un zip classique).", method];
    }
    free(inBuf);
    free(outBuf);
    fclose(out);
    (void)uncompSize;
    if (!ok) {
        [[NSFileManager defaultManager] removeItemAtPath:destPath error:nil];
        if (error && !*error) *error = [NSString stringWithFormat:@"Extraction de %@ échouée (disque plein ou zip abîmé ?).", destPath.lastPathComponent];
    }
    return ok;
}

static NSInteger walkZip(NSString *zipPath, NSString *destDir, void (NS_NOESCAPE ^entry)(NSString *, uint64_t, uint32_t), NSString **error)
{
    NSInteger extracted = -1;
    uint8_t *tail = NULL, *cd = NULL;
    FILE *zip = fopen(zipPath.fileSystemRepresentation, "rb");
    if (!zip) { if (error) *error = @"Impossible d'ouvrir le zip."; return -1; }

    {
        fseeko(zip, 0, SEEK_END);
        off_t fileSize = ftello(zip);
        size_t tailLen = (size_t)MIN((off_t)(65535 + 22 + 20), fileSize);
        tail = malloc(tailLen);
        fseeko(zip, fileSize - (off_t)tailLen, SEEK_SET);
        if (fread(tail, 1, tailLen, zip) != tailLen) FAIL(@"Lecture du zip impossible.");

        ssize_t eocd = -1;
        for (ssize_t i = (ssize_t)tailLen - 22; i >= 0; i--)
            if (rd32(tail + i) == 0x06054b50) { eocd = i; break; }
        if (eocd < 0) FAIL(@"Ce fichier n'est pas un zip valide.");

        uint64_t entries = rd16(tail + eocd + 10);
        uint64_t cdSize = rd32(tail + eocd + 12);
        uint64_t cdOffset = rd32(tail + eocd + 16);

        // ZIP64
        if (cdOffset == 0xFFFFFFFF || entries == 0xFFFF) {
            ssize_t loc = eocd - 20;
            if (loc < 0 || rd32(tail + loc) != 0x07064b50) FAIL(@"Zip64 invalide.");
            uint64_t z64Offset = rd64(tail + loc + 8);
            uint8_t z64[56];
            if (fseeko(zip, (off_t)z64Offset, SEEK_SET) != 0 || fread(z64, 1, 56, zip) != 56 || rd32(z64) != 0x06064b50)
                FAIL(@"Zip64 invalide.");
            entries = rd64(z64 + 32);
            cdSize = rd64(z64 + 40);
            cdOffset = rd64(z64 + 48);
        }

        cd = malloc((size_t)cdSize);
        if (!cd || fseeko(zip, (off_t)cdOffset, SEEK_SET) != 0 || fread(cd, 1, (size_t)cdSize, zip) != cdSize)
            FAIL(@"Répertoire du zip illisible.");

        extracted = 0;
        size_t pos = 0;
        for (uint64_t e = 0; e < entries; e++) {
            if (pos + 46 > cdSize || rd32(cd + pos) != 0x02014b50) { extracted = -1; FAIL(@"Répertoire du zip abîmé."); }
            const uint8_t *h = cd + pos;
            uint16_t method = rd16(h + 10);
            uint64_t compSize = rd32(h + 20), uncompSize = rd32(h + 24);
            uint16_t nameLen = rd16(h + 28), extraLen = rd16(h + 30), commentLen = rd16(h + 32);
            uint64_t localOffset = rd32(h + 42);
            NSString *name = [[NSString alloc] initWithBytes:h + 46 length:nameLen encoding:NSUTF8StringEncoding]
                ?: [[NSString alloc] initWithBytes:h + 46 length:nameLen encoding:NSISOLatin1StringEncoding];

            // Champ « extra » ZIP64 (0x0001)
            const uint8_t *x = h + 46 + nameLen, *xEnd = x + extraLen;
            while (x + 4 <= xEnd) {
                uint16_t tag = rd16(x), len = rd16(x + 2);
                const uint8_t *v = x + 4;
                if (tag == 0x0001) {
                    if (uncompSize == 0xFFFFFFFF && v + 8 <= x + 4 + len) { uncompSize = rd64(v); v += 8; }
                    if (compSize == 0xFFFFFFFF && v + 8 <= x + 4 + len) { compSize = rd64(v); v += 8; }
                    if (localOffset == 0xFFFFFFFF && v + 8 <= x + 4 + len) { localOffset = rd64(v); v += 8; }
                }
                x += 4 + len;
            }
            pos += 46 + nameLen + extraLen + commentLen;

            if ([name hasSuffix:@"/"] || !safeRelativePath(name)) continue;
            if (entry) { entry(name, uncompSize, rd32(h + 16)); extracted++; continue; }
            NSString *dest = [destDir stringByAppendingPathComponent:name];
            if (!extractEntry(zip, localOffset, method, compSize, uncompSize, dest, error)) { extracted = -1; goto done; }
            extracted++;
        }
    }

done:
    free(tail);
    free(cd);
    fclose(zip);
    return extracted;
}

NSInteger RetrovaUnzip(NSString *zipPath, NSString *destDir, NSString **error)
{
    return walkZip(zipPath, destDir, nil, error);
}

NSInteger RetrovaZipList(NSString *zipPath, void (NS_NOESCAPE ^entry)(NSString *, uint64_t, uint32_t))
{
    return walkZip(zipPath, @"", entry, NULL);
}
