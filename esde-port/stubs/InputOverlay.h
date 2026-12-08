// Rétrova — manette tactile d'ES-DE (partie mobile d'ES-DE, non publique) : interface minimale pour
// l'essai de compilation. L'implémentation viendra de Rétrova.
#ifndef ES_CORE_INPUT_OVERLAY_H
#define ES_CORE_INPUT_OVERLAY_H
#include "utils/MathUtil.h"
#include <SDL2/SDL_events.h>
#include <vector>
class InputOverlay {
public:
    enum TriggerButtons { TRIGGER_LEFT = -10, TRIGGER_RIGHT = -11 };
    static InputOverlay& getInstance() { static InputOverlay instance; return instance; }
    void init() {}
    void createButtons() {}
    void clearButtons() {}
    void update(int deltaTime) {}
    void render(const glm::mat4& parentTrans) {}
    void resetFadeTimer() {}
    void unselectAllButtons() {}
    int getButtonId(const SDL_EventType eventType, const float fingerID, const float x, const float y,
                     const std::vector<int>* buttonList = nullptr) { return -2; }
};
#endif
