#ifndef RETROVA_CHD_H
#define RETROVA_CHD_H
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
/// Rappel de progression (0…1) ; renvoyer 0 pour annuler.
typedef int (*retrova_chd_progress)(void *context, double complete, double ratio);
/// Convertit .cue/.gdi/.iso/.toc/.nrg en .chd. 0 = succès, -1 = erreur, -2 = annulé.
int retrova_chd_create_cd(const char *input, const char *output, retrova_chd_progress progress,
                          void *context, char *err, size_t errlen);
#ifdef __cplusplus
}
#endif
#endif
