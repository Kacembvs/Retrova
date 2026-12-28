// Rétrova — extraction d'archives .7z (LZMA SDK, domaine public).
// Chaque « dossier » 7z est décodé en mémoire puis écrit fichier par fichier.
#include "Retrova7z.h"
#include "Precomp.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <sys/stat.h>
#include "7z.h"
#include "7zAlloc.h"
#include "7zBuf.h"
#include "7zCrc.h"
#include "7zFile.h"

static const ISzAlloc kAlloc = { SzAlloc, SzFree };
static const ISzAlloc kAllocTemp = { SzAllocTemp, SzFreeTemp };

static void utf16ToUtf8(const UInt16 *src, char *dst, size_t dstLen)
{
    size_t o = 0;
    for (size_t i = 0; src[i] && o + 4 < dstLen; i++) {
        uint32_t c = src[i];
        if (c >= 0xD800 && c < 0xDC00 && src[i + 1] >= 0xDC00 && src[i + 1] < 0xE000) {
            c = 0x10000 + ((c - 0xD800) << 10) + (src[i + 1] - 0xDC00);
            i++;
        }
        if (c < 0x80) dst[o++] = (char)c;
        else if (c < 0x800) { dst[o++] = (char)(0xC0 | (c >> 6)); dst[o++] = (char)(0x80 | (c & 0x3F)); }
        else if (c < 0x10000) { dst[o++] = (char)(0xE0 | (c >> 12)); dst[o++] = (char)(0x80 | ((c >> 6) & 0x3F)); dst[o++] = (char)(0x80 | (c & 0x3F)); }
        else { dst[o++] = (char)(0xF0 | (c >> 18)); dst[o++] = (char)(0x80 | ((c >> 12) & 0x3F)); dst[o++] = (char)(0x80 | ((c >> 6) & 0x3F)); dst[o++] = (char)(0x80 | (c & 0x3F)); }
    }
    dst[o] = 0;
}

static int safeName(char *name)
{
    for (char *p = name; *p; p++) if (*p == '\\') *p = '/';
    if (name[0] == '/' || name[0] == 0) return 0;
    if (!strncmp(name, "__MACOSX/", 9)) return 0;
    const char *p = name;
    while (p) {
        if (!strncmp(p, "..", 2) && (p[2] == '/' || p[2] == 0)) return 0;
        p = strchr(p, '/');
        if (p) p++;
    }
    return 1;
}

static void makeParents(char *path)
{
    for (char *p = path + 1; *p; p++)
        if (*p == '/') { *p = 0; mkdir(path, 0755); *p = '/'; }
}

int Retrova7zExtract(const char *archivePath, const char *destDir, char *err, size_t errLen)
{
    CFileInStream archiveStream;
    CLookToRead2 lookStream;
    CSzArEx db;
    UInt16 *name16 = NULL;
    size_t name16Len = 0;
    UInt32 blockIndex = 0xFFFFFFFF;
    Byte *outBuffer = NULL;
    size_t outBufferSize = 0;
    int extracted = -1;
    SRes res;

    if (InFile_Open(&archiveStream.file, archivePath)) {
        snprintf(err, errLen, "Impossible d'ouvrir l'archive 7z.");
        return -1;
    }
    FileInStream_CreateVTable(&archiveStream);
    archiveStream.wres = 0;
    LookToRead2_CreateVTable(&lookStream, False);
    lookStream.buf = (Byte *)ISzAlloc_Alloc(&kAlloc, (size_t)1 << 18);
    lookStream.bufSize = (size_t)1 << 18;
    lookStream.realStream = &archiveStream.vt;
    LookToRead2_INIT(&lookStream)
    CrcGenerateTable();
    SzArEx_Init(&db);

    res = SzArEx_Open(&db, &lookStream.vt, &kAlloc, &kAllocTemp);
    if (res != SZ_OK) {
        snprintf(err, errLen, res == SZ_ERROR_UNSUPPORTED ? "Format 7z non pris en charge." : "Archive 7z illisible ou abîmée (%d).", res);
        goto done;
    }

    extracted = 0;
    mkdir(destDir, 0755);
    for (UInt32 i = 0; i < db.NumFiles; i++) {
        size_t len = SzArEx_GetFileNameUtf16(&db, i, NULL);
        if (len > name16Len) {
            free(name16);
            name16Len = len;
            name16 = (UInt16 *)malloc(name16Len * sizeof(UInt16));
        }
        SzArEx_GetFileNameUtf16(&db, i, name16);
        char name[2048];
        utf16ToUtf8(name16, name, sizeof(name));
        if (!safeName(name)) continue;

        char path[4096];
        snprintf(path, sizeof(path), "%s/%s", destDir, name);
        if (SzArEx_IsDir(&db, i)) {
            makeParents(path);
            mkdir(path, 0755);
            continue;
        }

        size_t offset = 0, outSizeProcessed = 0;
        res = SzArEx_Extract(&db, &lookStream.vt, i, &blockIndex, &outBuffer, &outBufferSize,
                             &offset, &outSizeProcessed, &kAlloc, &kAllocTemp);
        if (res != SZ_OK) {
            snprintf(err, errLen, res == SZ_ERROR_MEM
                     ? "Pas assez de mémoire pour décompresser ce 7z (archive « solide » trop grosse). Utilise plutôt un .zip."
                     : (res == SZ_ERROR_UNSUPPORTED ? "Méthode de compression 7z non prise en charge." : "Échec de décompression 7z (%d)."), res);
            extracted = -1;
            goto done;
        }
        makeParents(path);
        FILE *out = fopen(path, "wb");
        if (!out || fwrite(outBuffer + offset, 1, outSizeProcessed, out) != outSizeProcessed) {
            if (out) fclose(out);
            remove(path);
            snprintf(err, errLen, "Écriture impossible (espace disque ?) : %s", name);
            extracted = -1;
            goto done;
        }
        fclose(out);
        extracted++;
    }

done:
    ISzAlloc_Free(&kAlloc, outBuffer);
    SzArEx_Free(&db, &kAlloc);
    ISzAlloc_Free(&kAlloc, lookStream.buf);
    File_Close(&archiveStream.file);
    free(name16);
    return extracted;
}

int Retrova7zList(const char *archivePath, void *context,
                  void (*entry)(void *context, const char *name, unsigned long long size, unsigned int crc))
{
    CFileInStream archiveStream;
    CLookToRead2 lookStream;
    CSzArEx db;
    int count = -1;

    if (InFile_Open(&archiveStream.file, archivePath)) return -1;
    FileInStream_CreateVTable(&archiveStream);
    archiveStream.wres = 0;
    LookToRead2_CreateVTable(&lookStream, False);
    lookStream.buf = (Byte *)ISzAlloc_Alloc(&kAlloc, (size_t)1 << 18);
    lookStream.bufSize = (size_t)1 << 18;
    lookStream.realStream = &archiveStream.vt;
    LookToRead2_INIT(&lookStream)
    CrcGenerateTable();
    SzArEx_Init(&db);

    if (lookStream.buf && SzArEx_Open(&db, &lookStream.vt, &kAlloc, &kAllocTemp) == SZ_OK) {
        count = 0;
        for (UInt32 i = 0; i < db.NumFiles; i++) {
            if (SzArEx_IsDir(&db, i)) continue;
            size_t len = SzArEx_GetFileNameUtf16(&db, i, NULL);
            UInt16 *name16 = (UInt16 *)malloc(len * sizeof(UInt16));
            if (!name16) break;
            SzArEx_GetFileNameUtf16(&db, i, name16);
            char name[2048];
            utf16ToUtf8(name16, name, sizeof(name));
            free(name16);
            if (!safeName(name)) continue;
            entry(context, name, (unsigned long long)SzArEx_GetFileSize(&db, i),
                  SzBitWithVals_Check(&db.CRCs, i) ? db.CRCs.Vals[i] : 0);
            count++;
        }
    }
    SzArEx_Free(&db, &kAlloc);
    ISzAlloc_Free(&kAlloc, lookStream.buf);
    File_Close(&archiveStream.file);
    return count;
}
