// Remplace xenia/ui/ios/app/windowed_app_context_ios.h (patch_x360_kit.py) : le strict nécessaire pour le noyau
// (messages, clavier et succès demandés par un jeu) et pour la fenêtre, sans l'interface de l'app XeniOS.
#ifndef XENIA_UI_WINDOWED_APP_CONTEXT_IOS_H_
#define XENIA_UI_WINDOWED_APP_CONTEXT_IOS_H_

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

#include "xenia/ui/ios/game/achievement_notification_payload.h"
#include "xenia/ui/windowed_app_context.h"

#ifdef __OBJC__
@class UIView;
@class UIViewController;
#else
typedef struct objc_object UIView;
typedef struct objc_object UIViewController;
#endif

namespace xe {
namespace ui {

class IOSWindowedAppContext final : public WindowedAppContext {
 public:
  explicit IOSWindowedAppContext(UIView* view) : view_(view) {}

  UIView* metal_view() const { return view_; }
  UIViewController* view_controller() const { return nullptr; }

  // Bloquent le fil appelant jusqu'à la réponse du joueur (ou l'arrêt du jeu)
  bool PromptMessageBoxUI(const std::string& title, const std::string& text,
                          const std::vector<std::string>& buttons, uint32_t default_button,
                          uint32_t* selected_button_out) const;
  bool PromptKeyboardUI(const std::string& title, const std::string& description,
                        const std::string& default_text, size_t max_length, std::string* text_out,
                        bool* cancelled_out) const;
  // Rétrova a un seul joueur, déjà connecté
  bool PromptSignInUI(uint32_t, uint32_t) const { return true; }
  bool PromptAchievementsUI(uint32_t, uint32_t) const { return false; }
  bool PromptGamerCardUI(uint32_t, uint64_t) const { return false; }
  bool PromptOnlinePanel(uint32_t) const { return false; }
  void PresentAchievementNotification(const AchievementNotificationPayload& payload) const;

 protected:
  void NotifyUILoopOfPendingFunctions() override;
  void PlatformQuitFromUIThread() override {}

 private:
  UIView* view_;
};

}  // namespace ui
}  // namespace xe

#endif  // XENIA_UI_WINDOWED_APP_CONTEXT_IOS_H_
