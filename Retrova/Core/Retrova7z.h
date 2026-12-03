#ifndef RETROVA_7Z_H
#define RETROVA_7Z_H
#include <stddef.h>

/// Extrait une archive .7z dans destDir. Renvoie le nombre de fichiers extraits, ou -1 (message dans err).
int Retrova7zExtract(const char *archivePath, const char *destDir, char *err, size_t errLen);

#endif
