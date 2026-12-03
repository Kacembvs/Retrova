#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Extrait une archive .zip (stockée ou « deflate », ZIP64 compris) dans destDir.
/// Renvoie le nombre de fichiers extraits, ou -1 en cas d'erreur (message dans *error).
NSInteger RetrovaUnzip(NSString *zipPath, NSString *destDir, NSString * _Nullable * _Nullable error);

NS_ASSUME_NONNULL_END
