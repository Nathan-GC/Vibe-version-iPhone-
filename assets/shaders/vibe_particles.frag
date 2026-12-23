#include <flutter/runtime_effect.glsl>

// Particules audio-réactives (Vibe Engine) — superposées à FluidBackground.
// Uniforms fournis depuis Dart (voir _FluidPainter) dans l'ordre déclaré :
// chaque float/vec occupe un ou plusieurs "slots" consécutifs de
// FragmentShader.setFloat, d'où l'ordre strict ci-dessous.
uniform float uTime;        // secondes écoulées, montant en continu
uniform vec2 uResolution;   // taille du canvas en pixels
uniform float uTempo;       // BPM du morceau en cours (TempoSyncController)
uniform vec3 uPrimaryColor; // couleur d'accent de la Vibe active (0..1)
uniform float uStyle;       // 1=synthwave 2=nature 3=étoiles
// Retro (styleIndex 1) uniquement — 1.0 quand la pochette est masquée
// (`VibeVisual.showCoverImage`, voir VibeCustomizerScreen) : le bloc Titre/
// Artiste remonte alors dans la Column du Player (voir MasterPlayerScreen),
// vers la zone où le soleil se dessinait par défaut — repoussé plus haut/
// réduit dans ce cas précis pour ne jamais chevaucher le texte, plutôt que
// de dégrader sa taille/position habituelle quand la pochette reste visible.
uniform float uCoverHidden;

out vec4 fragColor;

vec2 hash21(float p) {
  vec3 p3 = fract(vec3(p) * vec3(0.1031, 0.1030, 0.0973));
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.xx + p3.yz) * p3.zy);
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uResolution;
  float aspect = uResolution.x / uResolution.y;
  vec2 auv = vec2(uv.x * aspect, uv.y);

  // Pulsation synchronisée au BPM — même logique que le halo de
  // FluidBackground (pic à mi-battement, retombe aux bords).
  float beatsPerSecond = max(uTempo, 1.0) / 60.0;
  float beatPhase = fract(uTime * beatsPerSecond);
  float pulse = 1.0 - abs(beatPhase - 0.5) * 2.0;

  int styleIndex = int(uStyle + 0.5);
  vec3 color = vec3(0.0);
  float alpha = 0.0;

  if (styleIndex == 1) {
    // Synthwave 80s (Blade Runner / Outrun) : remplace entièrement l'ancien
    // effet de braises montantes. Couche opaque à elle seule (alpha = 1) —
    // un dégradé de ciel "marqué" se lirait mal derrière les halos flous du
    // fond général (FluidBackground), donc ce style possède son propre ciel.
    float horizonY = 0.62;

    vec3 skyTop = vec3(0.0706, 0.0, 0.1686);  // #12002B — nuit violette profonde
    vec3 skyHorizon = vec3(1.0, 0.0, 0.498);  // #FF007F — ligne d'horizon néon
    vec3 scene = mix(skyTop, skyHorizon, pow(clamp(uv.y / horizonY, 0.0, 1.0), 1.6));

    if (uv.y < horizonY) {
      // Soleil couchant strié : dégradé jaune -> rose, tranché par des
      // bandes horizontales qui s'élargissent vers le bas (effet "vinyle
      // découpé"), classique de l'iconographie synthwave. Position/rayon de
      // base déjà remontés une première fois (QA — Section 2.A, centre à 42%
      // -> 28% de hauteur) pour rester dans une zone "ciel" au-dessus de la
      // grille. Toujours pas suffisant quand la pochette est masquée
      // (`uCoverHidden`, retest QA) : le bloc Titre/Artiste remonte alors
      // encore plus haut dans la Column du Player — repoussé une seconde
      // fois et réduit spécifiquement dans ce cas (centre à 16%, rayon 0.12)
      // pour ne plus jamais le chevaucher, plutôt que de dégrader la taille
      // habituelle du soleil quand la pochette reste affichée.
      vec2 sunCenter = vec2(0.5 * aspect, horizonY - (uCoverHidden > 0.5 ? 0.46 : 0.34));
      float sunRadius = uCoverHidden > 0.5 ? 0.12 : 0.15;
      float distToSun = distance(auv, sunCenter);
      float sunMask = smoothstep(sunRadius, sunRadius - 0.008, distToSun);

      float sunT = clamp((auv.y - (sunCenter.y - sunRadius)) / (sunRadius * 2.0), 0.0, 1.0);
      vec3 sunColor = mix(vec3(1.0, 0.87, 0.35), vec3(1.0, 0.15, 0.55), sunT);

      float bandCount = mix(5.0, 16.0, sunT);
      float bandPhase = fract((auv.y - sunCenter.y + sunRadius) * bandCount);
      float bandWidth = mix(0.72, 0.4, sunT);
      float band = step(bandPhase, bandWidth);

      scene = mix(scene, sunColor, sunMask * band);
    } else {
      // Grille de perspective 3D : un petit nombre de lignes EXPLICITES
      // (pas un motif périodique à haute fréquence, qui aliase et se réduit
      // à une bande illisible près de l'horizon) — lignes horizontales qui
      // reculent puis défilent vers l'utilisateur (asservi au tempo),
      // lignes verticales convergeant en droite vers le point de fuite.
      float t = clamp((uv.y - horizonY) / (1.0 - horizonY), 0.0, 1.0);
      float scrollSpeed = 0.5 * max(beatsPerSecond, 0.6);
      float scrollPhase = fract(uTime * scrollSpeed);

      float gridH = 0.0;
      for (int k = 0; k < 9; k++) {
        float z = float(k) + scrollPhase;
        float lineT = 1.0 / (z * 1.6 + 1.0);
        float dist = abs(t - lineT);
        float width = mix(0.004, 0.018, lineT);
        gridH = max(gridH, smoothstep(width, 0.0, dist));
      }

      float gridV = 0.0;
      for (int k = -3; k <= 3; k++) {
        float lineX = 0.5 * aspect + float(k) * 0.16 * t;
        float dist = abs(auv.x - lineX);
        float width = mix(0.002, 0.012, t);
        gridV = max(gridV, smoothstep(width, 0.0, dist));
      }

      float gridMask = clamp(max(gridH, gridV) * (1.0 + pulse * 0.3), 0.0, 1.0);
      vec3 gridColor = mix(vec3(1.0, 0.0, 0.5), vec3(0.0, 0.95, 1.0), t);

      scene = mix(scene, gridColor, gridMask);
    }

    color = scene;
    alpha = 1.0;
  } else if (styleIndex == 2) {
    // Nature : silhouettes de lianes/lierre suspendues (tracées en courbes
    // sinusoïdales superposées) relevées de quelques lucioles — remplace le
    // simple champ de lucioles isolées, jugé trop discret pour se lire comme
    // un décor végétal.
    vec3 vines = vec3(0.0);
    for (int v = 0; v < 6; v++) {
      float fv = float(v);
      vec2 seed = hash21(fv * 53.1 + 7.0);
      float baseX = seed.x;
      float freq = 3.0 + seed.y * 4.0;
      float phase = seed.x * 20.0;
      float amp = 0.035 + seed.y * 0.06;

      float vineX = baseX + sin(uv.y * freq + phase + uTime * 0.08) * amp * (0.3 + 0.7 * uv.y);
      float dx = auv.x - vineX * aspect;
      float width = mix(0.0035, 0.011, uv.y); // plus épais vers le bas (perspective)
      float lineMask = smoothstep(width, width * 0.2, abs(dx));

      vec3 vineColor = mix(vec3(0.03, 0.09, 0.04), vec3(0.16, 0.42, 0.22), 0.5 + 0.5 * sin(fv * 2.7));
      vines += vineColor * lineMask * 0.75;
    }
    color += vines;

    // Lucioles : dérive douce + scintillement, identique au comportement
    // précédent mais légèrement plus lumineuses pour ressortir sur le fond
    // assombri (voir VibePresetStyle.organic).
    for (int i = 0; i < 24; i++) {
      float fi = float(i);
      vec2 seed = hash21(fi * 17.0 + 1.0);
      float t = uTime * 0.15 + fi * 2.0;
      vec2 pos = fract(seed + vec2(sin(t) * 0.06, cos(t * 0.8) * 0.05));
      float twinkle = 0.5 + 0.5 * sin(uTime * 2.5 + fi * 12.9);
      float size = 0.0014 + 0.002 * twinkle;
      vec3 particleColor = mix(uPrimaryColor, vec3(0.75, 1.0, 0.6), 0.65);

      vec2 particleAuv = vec2(pos.x * aspect, pos.y);
      float d = distance(auv, particleAuv);
      float radius = size * (1.0 + pulse * 0.5);
      float glow = smoothstep(radius * 2.4, 0.0, d);
      color += particleColor * glow;
    }

    alpha = clamp(max(color.r, max(color.g, color.b)), 0.0, 1.0);
  } else {
    // Étoiles : champ stellaire en parallaxe (3 couches de vitesse).
    // NE PAS MODIFIER — preset Space figé à l'identique.
    for (int i = 0; i < 36; i++) {
      float fi = float(i);
      vec2 seed = hash21(fi * 17.0 + 1.0);
      float layer = mod(fi, 3.0);
      float speed = 0.015 + layer * 0.02;
      vec2 pos = fract(seed + vec2(uTime * speed, 0.0));
      float size = 0.0008 + (layer / 3.0) * 0.0022;
      vec3 particleColor = mix(uPrimaryColor, vec3(1.0), 0.75);

      vec2 particleAuv = vec2(pos.x * aspect, pos.y);
      float d = distance(auv, particleAuv);
      float radius = size * (1.0 + pulse * 0.5);
      float glow = smoothstep(radius * 2.2, 0.0, d);
      color += particleColor * glow;
    }

    alpha = clamp(max(color.r, max(color.g, color.b)), 0.0, 1.0);
  }

  fragColor = vec4(color, alpha);
}
