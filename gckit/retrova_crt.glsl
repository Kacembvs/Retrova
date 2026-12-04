/*
[configuration]

[OptionRangeFloat]
GUIName = Courbure
OptionName = CURVATURE
MinValue = 0.0
MaxValue = 0.25
StepAmount = 0.01
DefaultValue = 0.06

[OptionRangeFloat]
GUIName = Lignes de balayage
OptionName = SCANLINE_LINES
MinValue = 224.0
MaxValue = 576.0
StepAmount = 8.0
DefaultValue = 480.0

[OptionRangeFloat]
GUIName = Intensité des lignes
OptionName = SCANLINE_STRENGTH
MinValue = 0.0
MaxValue = 1.0
StepAmount = 0.05
DefaultValue = 0.45

[OptionRangeFloat]
GUIName = Masque de phosphores
OptionName = MASK_STRENGTH
MinValue = 0.0
MaxValue = 0.6
StepAmount = 0.05
DefaultValue = 0.25

[/configuration]
*/

// Rétrova — rendu « télé cathodique » pour Dolphin : légère courbure de l'écran, lignes de balayage
// d'une télé 480 lignes, masque de phosphores rouge / vert / bleu et vignettage des bords.
// Écrit pour Rétrova (même effet que le CRT des autres consoles).

float2 CurveUV(float2 uv)
{
  float2 centered = uv * 2.0 - 1.0;
  float2 offset = centered.yx * centered.yx * GetOption(CURVATURE);
  centered += centered * offset;
  return centered * 0.5 + 0.5;
}

void main()
{
  // Coordonnées 0…1 dans l'image du jeu (la source peut n'occuper qu'une partie de la texture)
  float2 uv = (GetCoordinates() - src_rect.xy) / src_rect.zw;
  float2 curved = CurveUV(uv);

  if (curved.x < 0.0 || curved.x > 1.0 || curved.y < 0.0 || curved.y > 1.0)
  {
    SetOutput(float4(0.0, 0.0, 0.0, 1.0));
    return;
  }

  float3 color = SampleLocation(src_rect.xy + curved * src_rect.zw).rgb;

  // Lignes de balayage : chaque ligne de la télé est plus claire au centre, plus sombre entre deux lignes
  float line = curved.y * GetOption(SCANLINE_LINES);
  float beam = 0.5 + 0.5 * cos(6.2831853 * line);
  float scan = 1.0 - GetOption(SCANLINE_STRENGTH) * (1.0 - beam);
  // Les zones claires « débordent » un peu sur les lignes sombres, comme un vrai faisceau
  float luma = dot(color, float3(0.299, 0.587, 0.114));
  color *= mix(scan, 1.0, luma * 0.35);

  // Masque de phosphores : bandes R / V / B selon la colonne du pixel à l'écran
  int column = int(mod(gl_FragCoord.x, 3.0));
  float3 mask = float3(1.0 - GetOption(MASK_STRENGTH));
  if (column == 0) mask.r = 1.0;
  else if (column == 1) mask.g = 1.0;
  else mask.b = 1.0;
  color *= mask;

  // Compensation de luminosité (lignes et masque assombrissent l'image) et vignettage des bords
  color *= 1.0 + GetOption(SCANLINE_STRENGTH) * 0.35 + GetOption(MASK_STRENGTH) * 0.6;
  float2 edge = curved * (1.0 - curved);
  float vignette = clamp(pow(edge.x * edge.y * 15.0, 0.25), 0.0, 1.0);
  color *= vignette;

  SetOutput(float4(clamp(color, 0.0, 1.0), 1.0));
}
