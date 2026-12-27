// SPDX-License-Identifier: GPL-2.0-or-later
// Côté iOS de l'hôte PS Vita. Aucun en-tête Vita3K ici, aucun en-tête Apple dans RetrovaVitaHost.cpp : les deux
// définissent des noms identiques (Ptr…), ils ne peuvent pas se rencontrer.
#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace retrova {

std::string documents_path();
// Dossier du framework : shaders-builtin et game-fixes.txt
std::string resources_path();
std::string system_description();

// Vue du jeu (fil principal) et sa couche Metal
void *game_view();
void *metal_layer();
int drawable_width();
int drawable_height();
// Orientation de l'écran comptée comme Vita3K (0 debout, 1 couché haut à gauche, 2 à l'envers, 3 couché haut à droite)
int screen_rotation();

// Doigt sur l'image : phase 0 posé, 1 déplacé, 2 levé ; x et y de 0 à 1 dans la vue
using TouchHandler = void (*)(int phase, uint64_t finger, float x, float y);
void set_touch_handler(TouchHandler handler);

// Départ et retour de l'app à l'écran, chaleur et mémoire du téléphone (une seule fois) ; `handler` sur le fil principal
void observe_app(void (*handler)(bool active));

// Session audio de Rétrova, que SDL modifie en ouvrant et en fermant la sienne
void restore_audio_session();

// Clavier demandé par le jeu. `done` est appelée sur le fil principal (accepted = false : annulé)
void ask_text(const std::string &title, const std::string &initial, uint32_t max_length, std::function<void(bool accepted, const std::string &text)> done);
void close_text_prompt();

// PNG d'une image RGBA 8 bits
std::vector<uint8_t> png_from_rgba(const std::vector<uint32_t> &pixels, uint32_t width, uint32_t height);

void log(const std::string &line);

} // namespace retrova
