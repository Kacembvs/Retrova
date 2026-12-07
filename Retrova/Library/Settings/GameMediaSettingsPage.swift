import SwiftUI

/// Réglages › Affichage des jeux : ce que la liste des jeux montre, comme dans ES-DE (image du jeu, vidéo après
/// un délai, son, boucle, logo, résumé, informations). Tout se règle, rien n'est figé.
struct GameMediaSettingsPage: View {
    @AppStorage(GameMediaSettings.listImageKey) private var listImage = "cover"
    @AppStorage(GameMediaSettings.videoKey) private var video = true
    @AppStorage(GameMediaSettings.videoDelayKey) private var delay = GameMediaSettings.defaultDelay
    @AppStorage(GameMediaSettings.videoSoundKey) private var sound = true
    @AppStorage(GameMediaSettings.videoLoopKey) private var loop = true
    @AppStorage(GameMediaSettings.marqueeKey) private var marquee = true
    @AppStorage(GameMediaSettings.summaryKey) private var summary = true
    @AppStorage(GameMediaSettings.panelsKey) private var panels = true

    var body: some View {
        SettingsPage(title: "Affichage des jeux", sections: sections)
    }

    private var sections: [SettingSection] {
        let options = GameMediaSettings.imageChoices.map { SettingOption(value: $0.0.rawValue, label: $0.1) }
        return [
            SettingSection(id: "image", title: "Image du jeu",
                           footer: "Image montrée à côté de la liste. Si le jeu n'a pas ce type d'image, c'est sa jaquette qui s'affiche.",
                           items: [
                SettingItem(id: "listImage", title: "Image affichée", icon: "photo", kind: .choice(options, $listImage))
            ]),
            SettingSection(id: "video", title: "Vidéo",
                           footer: "Comme ES-DE : l'image s'affiche, puis la vidéo du jeu la remplace en fondu après le délai choisi. Les vidéos viennent de ScreenScraper (Réglages › Scraper › Images et vidéos › Vidéos).",
                           items: [
                SettingItem(id: "video", title: "Vidéo du jeu", icon: "play.rectangle", kind: .toggle($video)),
                SettingItem(id: "delay", title: "Délai avant la vidéo", icon: "timer", enabled: video,
                            kind: .slider($delay, range: 0...10, step: 0.5, format: LaunchSettings.seconds)),
                SettingItem(id: "sound", title: "Son de la vidéo", subtitle: "Même en mode silencieux, comme le son des jeux",
                            icon: "speaker.wave.2", enabled: video, kind: .toggle($sound)),
                SettingItem(id: "loop", title: "En boucle", subtitle: "Sinon, la vidéo joue une fois puis l'image revient",
                            icon: "repeat", enabled: video, kind: .toggle($loop))
            ]),
            SettingSection(id: "info", title: "Sous l'image et à droite", items: [
                SettingItem(id: "marquee", title: "Logo du jeu à la place du titre", icon: "textformat.size", kind: .toggle($marquee)),
                SettingItem(id: "summary", title: "Résumé du jeu", icon: "text.alignleft", kind: .toggle($summary)),
                SettingItem(id: "panels", title: "Informations (note, sortie, genre…)", icon: "square.grid.2x2", kind: .toggle($panels))
            ]),
            SettingSection(id: "viewer", title: "Visionneuse",
                           footer: "Toutes les images, la vidéo et le manuel du jeu en plein écran : bouton Y de la manette, ou appui long sur l'image. ◀ ▶ ou un glissement pour changer, B pour fermer.",
                           items: [
                SettingItem(id: "reset", title: "Rétablir par défaut", icon: "arrow.uturn.backward", kind: .run {
                    GameMediaSettings.resetToDefaults()
                    listImage = "cover"; video = true; delay = GameMediaSettings.defaultDelay
                    sound = true; loop = true; marquee = true; summary = true; panels = true
                })
            ])
        ]
    }
}
