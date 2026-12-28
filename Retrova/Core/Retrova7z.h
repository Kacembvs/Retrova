#ifndef RETROVA_7Z_H
#define RETROVA_7Z_H
#include <stddef.h>

/// Extrait une archive .7z dans destDir. Renvoie le nombre de fichiers extraits, ou -1 (message dans err).
int Retrova7zExtract(const char *archivePath, const char *destDir, char *err, size_t errLen);

/// Liste le contenu d'une archive .7z sans rien extraire : un appel par fichier (nom UTF-8, taille, empreinte CRC-32, 0 si absente).
/// Renvoie le nombre de fichiers, ou -1 si l'archive est illisible.
int Retrova7zList(const char *archivePath, void *context,
                  void (*entry)(void *context, const char *name, unsigned long long size, unsigned int crc));

#endif
