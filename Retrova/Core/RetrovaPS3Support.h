#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// iOS a-t-il accordé la « limite de mémoire augmentée » à cette installation de Rétrova ?
BOOL RetrovaHasIncreasedMemoryLimit(void);
/// Les réservations d'adresses du moteur PS3 (29 Go, sans mémoire réelle) sont-elles possibles maintenant ?
/// Vérifié AVANT de charger le moteur : il ferme l'app quand iOS les refuse.
BOOL RetrovaCanReservePS3Memory(void);

/// Le moteur PS3 installe ses gestionnaires de fautes (SIGSEGV…) dès son chargement. Ils ne doivent servir que
/// pendant une partie PS3, sinon ils recevraient les fautes des autres moteurs (PS2, Dolphin, Flycast).
void RetrovaPS3SignalsBeforeLoad(void);
void RetrovaPS3SignalsAfterLoad(void);
void RetrovaPS3SignalsActivate(BOOL active);

/// Le moteur PS Vita installe les siens à sa première préparation, une seule fois : même échange, il ne les garde que
/// pendant une partie PS Vita. À appeler avant sa préparation, puis quand son jeu est arrêté.
void RetrovaVitaSignalsActivate(BOOL active);

NS_ASSUME_NONNULL_END
