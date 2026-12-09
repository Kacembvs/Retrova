// Rétrova — manette tactile d'ES-DE (remplace l'InputOverlay mobile, non public).
// Même interface qu'ES-DE : InputManager lui envoie les doigts (SDL_FINGER*), elle répond par le bouton
// touché ; Window l'actualise et la dessine. Dessins : resources/graphics/overlay d'ES-DE (MIT).
// Réglages d'ES-DE respectés : InputTouchOverlaySize, InputTouchOverlayOpacity, InputTouchOverlayFadeTime,
// InputControllerType (symboles des boutons).
#include "InputOverlay.h"

#include "Settings.h"
#include "components/ImageComponent.h"
#include "renderers/Renderer.h"

#include <SDL2/SDL_gamecontroller.h>
#include <SDL2/SDL_touch.h>

#include <algorithm>
#include <cmath>

// Zone où ES-DE dessine (zone sûre de l'iPhone), en fraction de la fenêtre : gauche, haut, largeur, hauteur.
// Fournie par ESDEGlue.mm. Les boutons sont dessinés dans cette zone ; les doigts arrivent en fraction de
// toute la fenêtre et sont ramenés dans la zone.
extern "C" void retrova_esde_draw_area(float* out);

namespace
{
    enum class Kind { Face, Pill, Dpad };
}

struct InputOverlay::Button {
    int id {0};
    Kind kind {Kind::Face};
    float x {0.0f}; // centre, en pixels
    float y {0.0f};
    float w {0.0f};
    float h {0.0f};
    std::unique_ptr<ImageComponent> image;
};

InputOverlay& InputOverlay::getInstance()
{
    static InputOverlay instance;
    return instance;
}

InputOverlay::InputOverlay() {}
InputOverlay::~InputOverlay() {}

void InputOverlay::init()
{
    if (Settings::getInstance()->getBool("InputTouchOverlay"))
        createButtons();
}

void InputOverlay::clearButtons()
{
    mButtons.clear();
    mFingers.clear();
}

void InputOverlay::resetFadeTimer()
{
    mTimer = 0;
    mAlpha = 1.0f;
}

void InputOverlay::unselectAllButtons() { mFingers.clear(); }

bool InputOverlay::isPressed(int id) const
{
    for (const auto& finger : mFingers)
        if (finger.second == id)
            return true;
    return false;
}

void InputOverlay::createButtons()
{
    mButtons.clear();
    mFingers.clear();

    const float W {Renderer::getScreenWidth()};
    const float H {Renderer::getScreenHeight()};
    if (W <= 0.0f || H <= 0.0f)
        return;
    mScreenWidth = W;
    mScreenHeight = H;

    // Taille choisie dans le menu d'ES-DE.
    const std::string& sizeName {Settings::getInstance()->getString("InputTouchOverlaySize")};
    mBuiltSize = sizeName;

    // Type de manette choisi dans ES-DE (réglages des manettes) : mêmes symboles que ses icônes d'aide.
    // Les boutons gardent leur place (A en bas, B à droite…) ; « inverser A et B » ne change que leur rôle.
    // Xbox : dessins d'origine de la manette tactile d'ES-DE. Autres : make_overlay_variants.py.
    const std::string& type {Settings::getInstance()->getString("InputControllerType")};
    mBuiltType = type;
    std::string faceSuffix;
    std::string pillSuffix;
    if (type == "ps123" || type == "ps4" || type == "ps5") {
        faceSuffix = "_PS";
        pillSuffix = type == "ps123" ? "_PS123" : (type == "ps4" ? "_PS4" : "_PS5");
    }
    else if (type == "switchpro") {
        faceSuffix = "_switch";
        pillSuffix = "_switch";
    }
    else if (type == "snes") {
        faceSuffix = "_SNES";
        pillSuffix = "_SNES";
    }
    else if (type == "xbox360") {
        pillSuffix = "_XBOX360";
    }
    auto face = [&](const char* letter) { return "button_" + std::string(letter) + faceSuffix + ".svg"; };
    auto pill = [&](const char* name) { return "button_" + std::string(name) + pillSuffix + ".svg"; };
    float k {1.0f};
    if (sizeName == "large")
        k = 1.25f;
    else if (sizeName == "small")
        k = 0.8f;
    else if (sizeName == "x-small")
        k = 0.6f;

    // La zone de dessin est déjà la zone sûre de l'iPhone : pas de marge supplémentaire.
    const float insL {0.0f};
    const float insT {0.0f};
    const float insR {0.0f};
    const float insB {0.0f};

    const float u {std::min(W, H)};
    const float m {u * 0.04f};
    // d : diamètre d'un bouton rond. Ne dépasse jamais ce que l'écran peut contenir.
    // En portrait, plus petite : la liste et la fiche du jeu restent visibles au-dessus.
    float d {u * (H > W ? 0.12f : 0.15f) * k};
    d = std::min(d, (W - insL - insR - 3.0f * m) / 6.4f);
    const bool portrait {H > W};
    // En paysage, la croix et les boutons restent dans les bandes de gauche et de droite (22 % de la largeur
    // chacune) : les boîtes de message et les menus d'ES-DE, centrés, ne sont pas recouverts.
    if (!portrait)
        d = std::min(d, (W * 0.22f - m) / 3.2f);
    mDiameter = d;
    const float s {1.1f * d}; // écart entre les boutons A/B/X/Y
    const float faceCx {W - insR - m - s - d * 0.5f};
    const float faceCy {H - insB - m - s - d * 0.5f};
    const float dpadCx {insL + m + 1.45f * d};
    const float dpadCy {faceCy};
    mDpadX = dpadCx;
    mDpadY = dpadCy;
    mDpadRadius = 1.75f * d;

    auto add = [&](int id, Kind kind, const std::string& svg, float x, float y, float w, float h, float rotation) {
        auto button = std::make_unique<Button>();
        button->id = id;
        button->kind = kind;
        button->x = x;
        button->y = y;
        button->w = w;
        button->h = h;
        // Comme le reste d'ES-DE : image non dynamique, chargée tout de suite. (forceLoad + non dynamique
        // laisse ES-DE sans données de texture et le fait planter.)
        button->image = std::make_unique<ImageComponent>(false, false);
        button->image->setImage(std::string(":/graphics/overlay/") + svg);
        button->image->setOrigin(0.5f, 0.5f);
        button->image->setResize(w, h);
        button->image->setPosition(x, y);
        if (rotation != 0.0f)
            button->image->setRotationDegrees(rotation);
        mButtons.push_back(std::move(button));
    };

    // Boutons de face, disposés comme sur une manette SDL : A en bas, B à droite, X à gauche, Y en haut.
    add(SDL_CONTROLLER_BUTTON_A, Kind::Face, face("a"), faceCx, faceCy + s, d, d, 0.0f);
    add(SDL_CONTROLLER_BUTTON_B, Kind::Face, face("b"), faceCx + s, faceCy, d, d, 0.0f);
    add(SDL_CONTROLLER_BUTTON_X, Kind::Face, face("x"), faceCx - s, faceCy, d, d, 0.0f);
    add(SDL_CONTROLLER_BUTTON_Y, Kind::Face, face("y"), faceCx, faceCy - s, d, d, 0.0f);

    // Croix : une flèche tournée quatre fois. Le dessin d'ES-DE est le bouton GAUCHE : grande pointe vers le
    // centre de la croix (à droite), petit triangle vers la gauche (la direction).
    const float aw {0.9f * d};
    const float ah {aw * 40.0f / 52.0f};
    const float g {0.95f * d};
    add(SDL_CONTROLLER_BUTTON_DPAD_RIGHT, Kind::Dpad, "button_dpad.svg", dpadCx + g, dpadCy, aw, ah, 180.0f);
    add(SDL_CONTROLLER_BUTTON_DPAD_DOWN, Kind::Dpad, "button_dpad.svg", dpadCx, dpadCy + g, aw, ah, 270.0f);
    add(SDL_CONTROLLER_BUTTON_DPAD_LEFT, Kind::Dpad, "button_dpad.svg", dpadCx - g, dpadCy, aw, ah, 0.0f);
    add(SDL_CONTROLLER_BUTTON_DPAD_UP, Kind::Dpad, "button_dpad.svg", dpadCx, dpadCy - g, aw, ah, 90.0f);

    // Épaules (L1/R1) et gâchettes (L2/R2) : en haut dans les coins ; en portrait, juste au-dessus
    // des boutons pour ne pas cacher l'en-tête du thème.
    const float pw {1.5f * d};
    const float ph {pw * 30.0f / 78.0f};
    const float lx {insL + m + pw * 0.5f};
    const float rx {W - insR - m - pw * 0.5f};
    float shoulderY {insT + m + ph * 0.5f};
    float triggerY {shoulderY + ph * 1.2f};
    if (portrait) {
        shoulderY = faceCy - s - d * 0.5f - m - ph * 0.5f;
        triggerY = shoulderY - ph * 1.2f;
    }
    add(SDL_CONTROLLER_BUTTON_LEFTSHOULDER, Kind::Pill, "button_shoulder_l.svg", lx, shoulderY, pw, ph, 0.0f);
    add(SDL_CONTROLLER_BUTTON_RIGHTSHOULDER, Kind::Pill, "button_shoulder_r.svg", rx, shoulderY, pw, ph, 0.0f);
    add(TRIGGER_LEFT, Kind::Pill, "button_trigger_l.svg", lx, triggerY, pw, ph, 0.0f);
    add(TRIGGER_RIGHT, Kind::Pill, "button_trigger_r.svg", rx, triggerY, pw, ph, 0.0f);

    // Select / Start. En paysage : sous les gâchettes, dans les bandes de côté (Select à gauche, Start à
    // droite), pour ne pas cacher les boutons des boîtes de message. En portrait : en bas, au centre.
    const float sw {0.8f * d};
    const float sh {sw * 38.0f / 52.0f};
    if (portrait) {
        const float sy {H - insB - m - sh * 0.5f};
        add(SDL_CONTROLLER_BUTTON_BACK, Kind::Pill, pill("back"), W * 0.5f - sw * 0.65f, sy, sw, sh, 0.0f);
        add(SDL_CONTROLLER_BUTTON_START, Kind::Pill, pill("start"), W * 0.5f + sw * 0.65f, sy, sw, sh, 0.0f);
    }
    else {
        const float sy {std::max(shoulderY, triggerY) + ph * 0.5f + m * 0.6f + sh * 0.5f};
        add(SDL_CONTROLLER_BUTTON_BACK, Kind::Pill, pill("back"), lx, sy, sw, sh, 0.0f);
        add(SDL_CONTROLLER_BUTTON_START, Kind::Pill, pill("start"), rx, sy, sw, sh, 0.0f);
    }

    mTimer = 0;
    mAlpha = 1.0f;
}

int InputOverlay::hitTest(float px, float py) const
{
    // Croix : un seul disque, découpé en quatre secteurs, avec une petite zone morte au centre.
    const float dx {px - mDpadX};
    const float dy {py - mDpadY};
    const float dist {std::sqrt(dx * dx + dy * dy)};
    if (dist <= mDpadRadius) {
        if (dist < 0.3f * mDiameter)
            return -2;
        if (std::fabs(dx) > std::fabs(dy))
            return dx > 0.0f ? SDL_CONTROLLER_BUTTON_DPAD_RIGHT : SDL_CONTROLLER_BUTTON_DPAD_LEFT;
        return dy > 0.0f ? SDL_CONTROLLER_BUTTON_DPAD_DOWN : SDL_CONTROLLER_BUTTON_DPAD_UP;
    }

    int best {-2};
    float bestDistance {1.0e9f};
    for (const auto& button : mButtons) {
        if (button->kind == Kind::Dpad)
            continue;
        const float bx {px - button->x};
        const float by {py - button->y};
        float distance {0.0f};
        if (button->kind == Kind::Face) {
            distance = std::sqrt(bx * bx + by * by);
            if (distance > 0.72f * mDiameter)
                continue;
        }
        else {
            // Zone de toucher plus large que le dessin, surtout en hauteur (boutons fins).
            const float halfW {button->w * 0.5f * 1.15f};
            const float halfH {std::max(button->h * 0.5f * 1.4f, 0.35f * mDiameter)};
            if (std::fabs(bx) > halfW || std::fabs(by) > halfH)
                continue;
            distance = std::sqrt(bx * bx + by * by);
        }
        if (distance < bestDistance) {
            bestDistance = distance;
            best = button->id;
        }
    }
    return best;
}

int InputOverlay::getButtonId(const SDL_EventType eventType, const float fingerID, const float x,
                              const float y, bool* releasedButton)
{
    if (releasedButton != nullptr)
        *releasedButton = false;
    if (mButtons.empty())
        return -2;

    const int finger {static_cast<int>(fingerID)};
    float area[4] {0.0f, 0.0f, 1.0f, 1.0f};
    retrova_esde_draw_area(area);
    const float px {(x - area[0]) / area[2] * mScreenWidth};
    const float py {(y - area[1]) / area[3] * mScreenHeight};

    // Un doigt posé, même à côté des boutons, réveille la manette si elle s'était effacée.
    resetFadeTimer();

    auto held = mFingers.find(finger);

    if (eventType == SDL_FINGERDOWN) {
        const int id {hitTest(px, py)};
        if (id == -2)
            return -2;
        mFingers[finger] = id;
        return id;
    }

    if (eventType == SDL_FINGERUP) {
        if (held == mFingers.end())
            return -2;
        const int id {held->second};
        mFingers.erase(held);
        return id;
    }

    if (eventType == SDL_FINGERMOTION) {
        const int now {hitTest(px, py)};
        if (held == mFingers.end()) {
            // Le doigt glisse sur un bouton sans être parti d'un bouton (ou après avoir quitté le
            // précédent) : il l'appuie.
            if (now == -2)
                return -2;
            mFingers[finger] = now;
            return now;
        }
        const int before {held->second};
        if (now == before)
            return -2;
        // Le doigt a quitté son bouton : on le relâche, puis on rejoue le mouvement pour que le
        // nouveau bouton (s'il y en a un) soit appuyé tout de suite, même si le doigt ne bouge plus.
        mFingers.erase(held);
        if (releasedButton != nullptr)
            *releasedButton = true;
        if (now != -2) {
            SDL_Event again {};
            again.type = SDL_FINGERMOTION;
            again.tfinger.touchId = SDL_GetNumTouchDevices() > 0 ? SDL_GetTouchDevice(0) : 0;
            again.tfinger.fingerId = static_cast<SDL_FingerID>(finger - 1);
            again.tfinger.x = x;
            again.tfinger.y = y;
            SDL_PushEvent(&again);
        }
        return before;
    }
    return -2;
}

void InputOverlay::update(int deltaTime)
{
    // Rotation de l'écran ou changement de taille : on replace tout.
    if (Renderer::getScreenWidth() != mScreenWidth || Renderer::getScreenHeight() != mScreenHeight ||
        mBuiltSize != Settings::getInstance()->getString("InputTouchOverlaySize") ||
        mBuiltType != Settings::getInstance()->getString("InputControllerType")) {
        createButtons();
        return;
    }

    const int fadeTime {Settings::getInstance()->getInt("InputTouchOverlayFadeTime")};
    if (fadeTime <= 0 || !mFingers.empty()) {
        mTimer = 0;
        mAlpha = std::min(1.0f, mAlpha + static_cast<float>(deltaTime) / 150.0f);
        return;
    }
    mTimer += deltaTime;
    if (mTimer > fadeTime * 1000)
        mAlpha = std::max(0.0f, mAlpha - static_cast<float>(deltaTime) / 400.0f);
}

void InputOverlay::render(const glm::mat4& parentTrans)
{
    if (mButtons.empty() || mAlpha <= 0.0f)
        return;

    float base {1.0f};
    const std::string& opacity {Settings::getInstance()->getString("InputTouchOverlayOpacity")};
    if (opacity == "low")
        base = 0.6f;
    else if (opacity == "verylow")
        base = 0.35f;

    for (const auto& button : mButtons) {
        button->image->setOpacity(base * mAlpha);
        button->image->render(parentTrans);
        // Bouton tenu : dessiné deux fois, le remplissage devient plus marqué.
        if (isPressed(button->id))
            button->image->render(parentTrans);
    }
}
