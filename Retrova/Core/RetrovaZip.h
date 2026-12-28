#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Extrait une archive .zip (stockée ou « deflate », ZIP64 compris) dans destDir.
/// Renvoie le nombre de fichiers extraits, ou -1 en cas d'erreur (message dans *error).
NSInteger RetrovaUnzip(NSString *zipPath, NSString *destDir, NSString * _Nullable * _Nullable error);

/// Liste le contenu d'un .zip sans rien extraire (nom, taille, empreinte CRC-32). Renvoie le nombre de fichiers, ou -1.
NSInteger RetrovaZipList(NSString *zipPath, void (NS_NOESCAPE ^entry)(NSString *name, uint64_t size, uint32_t crc));

NS_ASSUME_NONNULL_END
