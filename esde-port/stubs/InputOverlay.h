// Rétrova — manette tactile d'ES-DE.
// La partie mobile d'ES-DE n'est pas publique : ce fichier reprend l'interface qu'ES-DE utilise
// (InputManager, Window, GuiMenu) et l'implémentation est celle de Rétrova (glue/InputOverlay.cpp).
// Les dessins des boutons sont ceux d'ES-DE (resources/graphics/overlay, MIT).
#ifndef ES_CORE_INPUT_OVERLAY_H
#define ES_CORE_INPUT_OVERLAY_H
#include "utils/MathUtil.h"
#include <SDL2/SDL_events.h>
#include <map>
#include <memory>
#include <string>
#include <vector>

class InputOverlay {
public:
    enum TriggerButtons { TRIGGER_LEFT = -10, TRIGGER_RIGHT = -11 };

    static InputOverlay& getInstance();
    ~InputOverlay();

    void init();
    // (Re)construit les boutons d'après la taille de l'écran et les réglages (taille, opacité).
    void createButtons();
    void clearButtons();
    void update(int deltaTime);
    void render(const glm::mat4& parentTrans);
    void resetFadeTimer();
    void unselectAllButtons();
    // Renvoie l'identifiant du bouton touché (SDL_CONTROLLER_BUTTON_* ou TriggerButtons), ou -2 si
    // le doigt ne change rien. releasedButton = true quand le bouton renvoyé vient d'être relâché.
    int getButtonId(const SDL_EventType eventType, const float fingerID, const float x, const float y,
                    bool* releasedButton = nullptr);

private:
    InputOverlay();
    InputOverlay(const InputOverlay&) = delete;
    InputOverlay& operator=(const InputOverlay&) = delete;

    struct Button;
    int hitTest(float px, float py) const;
    bool isPressed(int id) const;

    std::vector<std::unique_ptr<Button>> mButtons;
    std::map<int, int> mFingers; // doigt -> bouton tenu
    float mScreenWidth {0.0f};
    float mScreenHeight {0.0f};
    std::string mBuiltSize;
    std::string mBuiltType;
    float mDiameter {0.0f};
    float mDpadX {0.0f};
    float mDpadY {0.0f};
    float mDpadRadius {0.0f};
    int mTimer {0};
    float mAlpha {1.0f};
};
#endif
