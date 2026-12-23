#include <flutter/runtime_effect.glsl>

// Vibe « Behind the window » : derrière la vitre d'un gratte-ciel, les néons de
// l'image de l'utilisateur respirent et crépitent, la pluie coule dessus.
//
// Portage du moteur réglé en vidéo avec l'utilisateur
// (tasks/behind-window/outils/neon.js). Tout ce qui change dans le temps est
// calculé en Dart, une fois par image affichée (neon_signal.dart) ; tout ce qui
// dépend de la photo l'est une fois par photo (neon_analysis.dart). Il ne reste
// ici que l'éclairage de chaque pixel.
//
// Rendu opaque : la photo est lue ici, aucune couche n'est nécessaire dessous.
// L'ordre des uniforms est celui de writeBehindWindowUniforms (Dart).
uniform float uTime;
uniform vec2 uResolution;
uniform vec2 uBackdropSize;  // 0 tant qu'aucune image n'est prête
uniform float uExposure;     // luminosité des parties les plus vives de la photo
uniform float uRain;         // 1 = pluie sur la vitre, 0 = vitre sèche
uniform vec4 uFx;            // halo qui pousse, halo au repos, averse éclairée, hologramme
uniform vec2 uPink;          // centre et demi-largeur de la teinte, en tours
uniform vec2 uBlue;
uniform vec4 uSpark;         // faux contact : centre, puis échelle (taille physique fixe)
uniform float uSparkLevel;   // 1 = pas de faux contact
uniform vec4 uZone[12];      // enseignes : centre, demi-côtés (0 = emplacement vide)
uniform vec2 uLevel[12];     // niveau (1 = comme sur la photo), famille (0 rose, 1 bleu)

uniform sampler2D uBackdrop;
uniform sampler2D uBackdropBlur; // miniature de 48 px de large
uniform sampler2D uGlow;         // lumière des enseignes, étalée
uniform sampler2D uTubes;        // tubes seuls, en gris

out vec4 fragColor;

vec2 hash21(float p) {
  vec3 p3 = fract(vec3(p) * vec3(0.1031, 0.1030, 0.0973));
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.xx + p3.yz) * p3.zy);
}

float max3(vec3 c) { return max(c.r, max(c.g, c.b)); }

// Même cadrage que BoxFit.cover.
vec2 coverUV(vec2 uv, float canvasAspect, float imageAspect) {
  vec2 result = uv;
  if (imageAspect > canvasAspect) {
    result.x = 0.5 + (uv.x - 0.5) * canvasAspect / imageAspect;
  } else {
    result.y = 0.5 + (uv.y - 0.5) * imageAspect / canvasAspect;
  }
  return result;
}

vec3 rgb2hsv(vec3 c) {
  vec4 K = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
  vec4 p = mix(vec4(c.bg, K.wz), vec4(c.gb, K.xy), step(c.b, c.g));
  vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
  float d = q.x - min(q.w, q.y);
  return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + 1e-10)), d / (q.x + 1e-10), q.x);
}

float hueMatch(float hue, vec2 range) {
  float d = abs(fract(hue - range.x + 0.5) - 0.5);
  return 1.0 - smoothstep(range.y, range.y + 0.045, d);
}

// x = part rose, y = part bleue du pixel. Le cœur presque blanc d'un tube est
// peu saturé : il n'est retenu que baigné dans un halo coloré.
vec2 neonMask(vec3 c, vec3 glow, vec3 around) {
  vec3 hsv = rgb2hsv(c);
  float strength = smoothstep(0.20, 0.50, hsv.y) * smoothstep(0.34, 0.74, hsv.z / uExposure);
  strength *= mix(0.55, 1.0, smoothstep(-0.06, 0.16, hsv.z - max3(around)));
  vec2 mask = vec2(hueMatch(hsv.x, uPink), hueMatch(hsv.x, uBlue)) * strength;
  float core = smoothstep(0.72, 0.95, hsv.z) * (1.0 - smoothstep(0.15, 0.45, hsv.y)) *
      smoothstep(0.10, 0.35, max3(glow));
  float pinkness = smoothstep(-0.02, 0.08, glow.r - glow.b * 0.62);
  return max(mask, core * vec2(pinkness, 1.0 - pinkness));
}

// Épaule douce : les hautes lumières saturent sans virer à l'aplat.
vec3 shoulder(vec3 c) {
  vec3 over = max(c - 0.8, 0.0);
  return min(c, 0.8) + 0.2 * (1.0 - exp(-over / 0.2));
}

// Averse au loin, une couche de filets obliques.
float streaks(vec2 p, float columns, float speed) {
  p.x += p.y * 0.055;
  float x = p.x * columns;
  float id = floor(x);
  vec2 h = hash21(id * 13.7 + columns);
  float y = fract(p.y * (0.9 + h.x) - uTime * speed * (0.75 + 0.5 * h.y) + h.x * 17.0);
  float body = smoothstep(0.94 - 0.07 * h.y, 1.0, y) * (1.0 - smoothstep(0.985, 1.0, y));
  float profile = 1.0 - smoothstep(0.05, 0.42, abs(fract(x) - 0.5));
  return body * profile * step(0.45, h.y);
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uResolution;
  float aspect = uResolution.x / uResolution.y;
  vec2 auv = vec2(uv.x * aspect, uv.y);
  bool ready = uBackdropSize.y > 0.0;
  float imageAspect = ready ? uBackdropSize.x / uBackdropSize.y : 1.0;
  vec2 imgUV = coverUV(uv, aspect, imageAspect);

  vec3 photo = vec3(0.02, 0.051, 0.102); // aplat nuit sans image
  vec3 scene = photo;
  vec3 glow = vec3(0.0);     // lumière des enseignes à cet endroit
  vec3 glowNow = vec3(0.0);  // celle qu'elles jettent à cet instant
  float haloLevel = 1.0;

  if (ready) {
    photo = texture(uBackdrop, imgUV).rgb;
    glow = texture(uGlow, imgUV).rgb;
    vec3 around = texture(uBackdropBlur, imgUV).rgb;
    vec2 mask = neonMask(photo, glow, around);
    float neon = clamp(mask.x + mask.y, 0.0, 1.0);

    // Niveau électrique : celui des enseignes proches, pondéré par la distance.
    // Chaque enseigne est un rectangle aux bords fondus. Le tube suit l'enseigne
    // de sa propre teinte ; le halo, plus large, les mélange toutes.
    vec2 tight = vec2(0.03), wide = vec2(0.03);
    float inside = 0.0;
    for (int i = 0; i < 12; i++) {
      vec4 zone = uZone[i];
      if (zone.z > 0.0) {
        vec2 offset = imgUV - zone.xy;
        vec2 d = offset / (zone.zw * 1.12 + 0.012);
        d *= d;
        float shape = exp(-dot(d, d));
        inside = max(inside, shape);
        shape *= mix(0.06, 1.0, (uLevel[i].y < 0.5 ? mask.x : mask.y) + 0.02);
        tight += shape * vec2(uLevel[i].x, 1.0);
        d = offset / (zone.zw * 1.5 + 0.05);
        d *= d;
        wide += exp(-dot(d, d)) * vec2(uLevel[i].x, 1.0);
      }
    }
    float level = tight.x / tight.y;
    haloLevel = wide.x / wide.y;

    // Faux contact : un seul morceau de tube, jamais le mur lisse ni le ciel à
    // côté, sinon une tache sombre y apparaîtrait.
    vec2 q = (imgUV - uSpark.xy) * uSpark.zw;
    float wall = exp(-0.8 * dot(q, q));
    q *= q;
    float tube = texture(uTubes, imgUV).r * smoothstep(0.0, 0.08, (max3(photo) - max3(around)) / uExposure);
    level *= mix(1.0, uSparkLevel, exp(-dot(q, q)) * tube);
    haloLevel *= mix(1.0, uSparkLevel, 0.3 * wall);

    float presence = smoothstep(0.03, 0.30, max3(glow));
    float up = max(haloLevel - 1.0, 0.0);
    float down = max(1.0 - haloLevel, 0.0);
    // Le cœur presque blanc d'une enseigne échappe au masque de teinte : tout
    // pixel vif à l'intérieur de l'enseigne la suit aussi.
    float body = max(neon, max(presence * 0.55, inside * presence * smoothstep(0.40, 0.75, max3(photo))));
    scene = photo * mix(1.0, level, body);
    // Éteint, le verre garde la teinte du tube, jamais un gris neutre.
    vec3 tint = glow / max(max3(glow), 0.02);
    scene *= mix(vec3(1.0), 0.35 + 0.65 * tint, body * clamp(1.0 - level, 0.0, 1.0));
    scene += neon * max(level - 1.0, 0.0) * (0.30 * photo * photo + 0.10 * photo / max(max3(photo), 0.05));
    // La lumière jetée autour s'éteint avec lui.
    scene *= 1.0 - 0.45 * down * presence * (1.0 - body);
    glowNow = glow * (uFx.y * (1.0 - down) + uFx.x * up);
    scene = max(scene + glowNow, vec3(0.0));

    if (uFx.w > 0.0) {
      // Hologramme : lignes de balayage et bande lumineuse, sur le bleu seulement.
      float lines = sin(imgUV.y * 1250.0 + uTime * 7.0);
      float band = 1.0 - smoothstep(0.0, 0.075, abs(fract(imgUV.y * 1.1 - uTime * 0.13) - 0.5));
      scene *= 1.0 + uFx.w * mask.y * (0.13 * lines + 0.55 * band);
    }
    if (uFx.z * uRain > 0.0) {
      // Averse derrière la vitre : invisible dans le noir, elle n'accroche que
      // la lumière des enseignes, comme une vraie pluie à contre-jour.
      float rain = 0.8 * streaks(auv, 95.0, 1.9) + 0.5 * streaks(auv + 3.1, 170.0, 1.5);
      scene += uFx.z * rain * glow * max(haloLevel, 0.0) * 1.1;
    }
    scene = shoulder(scene);
  }

  // Buée des bords : plus dense dans les coins, jamais un dégradé radial (qui
  // dessinait un faux hublot rond). Elle avance puis se retire en 11 s ; une
  // ondulation lente évite l'effet de cadre rectiligne.
  vec2 edgeDist = min(uv, 1.0 - uv) * uResolution / min(uResolution.x, uResolution.y);
  float fogReach = mix(0.16, 0.24, 0.5 - 0.5 * cos(uTime * 0.5712)) *
      (1.0 + 0.12 * sin(uv.x * 7.0 + uv.y * 5.0 + uTime * 0.2));
  float fog = 1.0 - smoothstep(0.0, fogReach, edgeDist.x) * smoothstep(0.0, fogReach, edgeDist.y);
  // Branche sur le masque : le centre de l'écran ne paie aucune lecture.
  if (fog > 0.002) {
    vec3 fogColor = vec3(0.62, 0.68, 0.74); // teinte laiteuse
    if (ready) {
      // 4 lectures à ±0,75 texel de la miniature : un flou doux qui ne coûte
      // rien. Bornées, sinon le bord opposé de l'image reviendrait ici.
      vec2 o = vec2(1.0 / 48.0, imageAspect / 48.0) * 0.75;
      vec3 blurred = 0.25 * (texture(uBackdropBlur, clamp(imgUV - o, 0.0, 1.0)).rgb +
          texture(uBackdropBlur, clamp(imgUV + vec2(o.x, -o.y), 0.0, 1.0)).rgb +
          texture(uBackdropBlur, clamp(imgUV + vec2(-o.x, o.y), 0.0, 1.0)).rgb +
          texture(uBackdropBlur, clamp(imgUV + o, 0.0, 1.0)).rgb);
      // La buée s'allume et s'éteint avec l'enseigne la plus proche.
      fogColor = mix(blurred, fogColor, 0.22) + glowNow * 1.25;
    }
    scene = mix(scene, fogColor, fog * (ready ? 0.6 : 0.14));
  }

  if (uRain > 0.5) {
    vec3 light = glow * max(haloLevel, 0.0);
    float lightAmount = clamp(max3(light) * 1.6, 0.0, 1.0);
    vec3 lightTint = light / max(max3(light), 0.02);

    // Perles immobiles, accrochées au verre : une par case d'une grille de
    // 5 × 8. Chaque pixel ne regarde que la sienne, au lieu des 40.
    vec2 cell = floor(uv * vec2(5.0, 8.0));
    vec2 seed = hash21((cell.x + cell.y * 5.0) * 71.3 + 5.0);
    vec2 bead = (cell + 0.06 + 0.88 * seed) / vec2(5.0, 8.0);
    float size = 0.0011 + fract(seed.x * 7.31) * 0.0016;
    float d = length(auv - vec2(bead.x * aspect, bead.y));
    float beadBody = 1.0 - smoothstep(size * 0.2, size, d);
    float beadRim = (1.0 - smoothstep(size * 0.9, size * 1.4, d)) - (1.0 - smoothstep(size * 0.2, size * 0.9, d));
    scene = mix(scene, mix(vec3(0.85, 0.92, 0.98), lightTint, 0.6 * lightAmount), beadBody * 0.3 + beadRim * 0.55);

    // Gouttes qui ruissellent : une par colonne, 14 en tout. Une goutte déborde
    // au plus d'une colonne, chaque pixel n'en regarde donc que trois.
    float column = floor(uv.x * 14.0);
    for (int k = -1; k <= 1; k++) {
      float id = column + float(k);
      if (id >= 0.0 && id < 14.0) {
        vec2 h = hash21(id * 23.9 + 11.0);
        float speed = 0.045 + h.y * 0.16;
        float x = (id + h.x) / 14.0 + sin(uTime * 1.4 + id * 1.7) * 0.006;
        vec2 delta = auv - vec2(x * aspect, fract(h.y * 7.77 + uTime * speed));
        float dropSize = 0.0036 + fract(h.x * 7.31) * 0.0046;

        // Traînée : la vitre essuyée laisse voir la photo telle quelle.
        float trail = (1.0 - smoothstep(0.0, dropSize * 0.5, abs(delta.x))) *
            (1.0 - smoothstep(0.0, dropSize * 12.0, -delta.y)) * step(delta.y, 0.0);
        scene = mix(scene, photo, trail * 0.3);

        vec2 oval = delta * vec2(1.0, 0.62);
        float dist = length(oval);
        if (dist < dropSize * 1.25) {
          // Loupe convexe : la scène est lue plus près du centre de la goutte,
          // telle qu'elle est éclairée à cet instant.
          vec2 lens = (dropSize - dist) * normalize(oval + 1e-4) * 2.2;
          vec3 through = ready ? texture(uBackdrop, clamp(imgUV + vec2(lens.x / aspect, lens.y), 0.0, 1.0)).rgb : photo;
          through = through * mix(1.0, haloLevel, lightAmount) + light * 0.35;
          float highlight = 1.0 - smoothstep(0.0, dropSize * 0.4, length(delta + dropSize * 0.3));
          float shadow = 1.0 - smoothstep(0.0, dropSize * 0.45, length(delta - vec2(0.32, 0.36) * dropSize));
          vec3 drop = mix(through * 1.05, mix(vec3(1.0), lightTint, 0.45 * lightAmount), highlight * 0.8);
          drop *= 1.0 - 0.45 * 0.6 * shadow;
          float body = 1.0 - smoothstep(dropSize * 0.82, dropSize, dist);
          float rim = (1.0 - smoothstep(dropSize, dropSize * 1.25, dist)) - body;
          scene = mix(scene, drop, clamp(max(max(body, rim * 0.7), highlight * 0.9), 0.0, 1.0));
        }
      }
    }
  }

  fragColor = vec4(clamp(scene, 0.0, 1.0), 1.0);
}
