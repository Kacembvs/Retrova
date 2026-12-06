import CoreGraphics

/// Place de l'image du jeu, téléphone debout, la même pour toutes les consoles (moteurs libretro et
/// intégrés) : centrée entre la barre du haut (sous la Dynamic Island) et les gâchettes L / R de la
/// manette tactile, sans toucher ni l'une ni les autres.
enum GameScreenLayout {
    /// Haut des commandes tactiles en mode debout, en fraction de la hauteur de l'écran (gâchettes L / R)
    static let controlsTopFraction: CGFloat = 0.52
    /// Place réservée à la barre du haut (pause, avance rapide, réglages) sous la zone sûre
    static let hudReserve: CGFloat = 44
    /// Marge minimale au-dessus des gâchettes
    static let controlsMargin: CGFloat = 12

    /// Bande disponible (en points, dans tout l'écran) : de sous la barre du haut jusqu'au-dessus des gâchettes
    static func portraitBand(screenHeight: CGFloat, safeTop: CGFloat) -> ClosedRange<CGFloat> {
        let top = safeTop + hudReserve
        let bottom = max(top + 1, screenHeight * controlsTopFraction - controlsMargin)
        return top...bottom
    }

    /// Image ajustée à la bande (toute la largeur si possible) et centrée verticalement dans la bande
    static func portraitRect(screen: CGSize, safeTop: CGFloat, aspect: CGFloat) -> CGRect {
        let band = portraitBand(screenHeight: screen.height, safeTop: safeTop)
        let bandHeight = band.upperBound - band.lowerBound
        var width = screen.width
        var height = width / aspect
        if height > bandHeight { height = bandHeight; width = height * aspect }
        return CGRect(x: (screen.width - width) / 2, y: band.lowerBound + (bandHeight - height) / 2,
                      width: width, height: height)
    }
}
