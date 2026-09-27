#version 460 core

#include <flutter/runtime_effect.glsl>

uniform vec2 uDestinationOrigin;
uniform vec2 uDestinationSize;
uniform float uExposure;
uniform vec3 uTemperatureRow0;
uniform vec3 uTemperatureRow1;
uniform vec3 uTemperatureRow2;
uniform float uSaturation;
uniform float uContrast;
uniform float uHighlights;
uniform float uShadows;
uniform float uWhites;
uniform float uBlacks;
uniform float uHueTurns;
uniform float uTintSoftGamut;
uniform float uTemperatureBlueProtection;
uniform float uTemperatureSoftGamut;
uniform vec3 uTintRow0;
uniform vec3 uTintRow1;
uniform vec3 uTintRow2;
uniform sampler2D uTexture;

out vec4 fragColor;

float clamp01(float value) {
  return clamp(value, 0.0, 1.0);
}

float srgbToLinear(float value) {
  float encoded = clamp01(value);
  return encoded <= 0.04045
      ? encoded / 12.92
      : pow((encoded + 0.055) / 1.055, 2.4);
}

float linearToSrgb(float value) {
  float linear = clamp01(value);
  return linear <= 0.0031308
      ? linear * 12.92
      : 1.055 * pow(linear, 1.0 / 2.4) - 0.055;
}

// Preserve an out-of-gamut OKLab conversion until the shared soft gamut map
// can reduce chroma. Clamping here used to turn bright foliage pastel.
float linearToSrgbExtended(float value) {
  return value <= 0.0031308
      ? value * 12.92
      : 1.055 * pow(value, 1.0 / 2.4) - 0.055;
}

vec3 srgbToLinear(vec3 value) {
  return vec3(
      srgbToLinear(value.r),
      srgbToLinear(value.g),
      srgbToLinear(value.b));
}

vec3 linearToSrgb(vec3 value) {
  return vec3(
      linearToSrgb(value.r),
      linearToSrgb(value.g),
      linearToSrgb(value.b));
}

float luminance(vec3 value);

vec3 tintSoftGamutMapLinear(vec3 value) {
  if (value.r >= 0.0 && value.r <= 1.0 &&
      value.g >= 0.0 && value.g <= 1.0 &&
      value.b >= 0.0 && value.b <= 1.0) {
    return value;
  }
  float lightness = clamp01(luminance(value));
  vec3 chroma = value - vec3(lightness);
  float boundaryScale = 1.0;
  if (chroma.r > 0.0) boundaryScale = min(boundaryScale, (1.0 - lightness) / chroma.r);
  if (chroma.g > 0.0) boundaryScale = min(boundaryScale, (1.0 - lightness) / chroma.g);
  if (chroma.b > 0.0) boundaryScale = min(boundaryScale, (1.0 - lightness) / chroma.b);
  if (chroma.r < 0.0) boundaryScale = min(boundaryScale, -lightness / chroma.r);
  if (chroma.g < 0.0) boundaryScale = min(boundaryScale, -lightness / chroma.g);
  if (chroma.b < 0.0) boundaryScale = min(boundaryScale, -lightness / chroma.b);
  boundaryScale = clamp01(boundaryScale);
  float scale = boundaryScale *
      (1.0 - 0.16 * pow(1.0 - boundaryScale, 2.0));
  return clamp(vec3(lightness) + chroma * scale, 0.0, 1.0);
}

vec3 temperatureBlueSkyProtectLinear(
    vec3 sourceLinear,
    vec3 adaptedLinear,
    float temperature) {
  float amount = abs(temperature);
  if (amount <= 0.0) {
    return adaptedLinear;
  }
  float high = max(sourceLinear.r, max(sourceLinear.g, sourceLinear.b));
  float low = min(sourceLinear.r, min(sourceLinear.g, sourceLinear.b));
  float blueDominance = max(0.0, sourceLinear.b - max(sourceLinear.r, sourceLinear.g));
  float blueSceneWeight = smoothstep(0.015, 0.12, blueDominance) *
      smoothstep(0.025, 0.25, high - low);
  float protection = 0.82 * blueSceneWeight * smoothstep(0.0, 0.25, amount);
  return mix(adaptedLinear, sourceLinear, protection);
}

float temperatureBlueSceneWeight(vec3 sourceLinear) {
  float high = max(sourceLinear.r, max(sourceLinear.g, sourceLinear.b));
  float low = min(sourceLinear.r, min(sourceLinear.g, sourceLinear.b));
  float blueDominance = max(0.0, sourceLinear.b - max(sourceLinear.r, sourceLinear.g));
  return smoothstep(0.015, 0.12, blueDominance) *
      smoothstep(0.025, 0.25, high - low);
}

float signedCubeRoot(float value) {
  return sign(value) * pow(abs(value), 1.0 / 3.0);
}

vec3 linearSrgbToOklab(vec3 value) {
  float l = signedCubeRoot(0.4122214708 * value.r + 0.5363325363 * value.g + 0.0514459929 * value.b);
  float m = signedCubeRoot(0.2119034982 * value.r + 0.6806995451 * value.g + 0.1073969566 * value.b);
  float s = signedCubeRoot(0.0883024619 * value.r + 0.2817188376 * value.g + 0.6299787005 * value.b);
  return vec3(
      0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
      1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
      0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s);
}

vec3 oklabToLinearSrgb(vec3 value) {
  float l = value.x + 0.3963377774 * value.y + 0.2158037573 * value.z;
  float m = value.x - 0.1055613458 * value.y - 0.0638541728 * value.z;
  float s = value.x - 0.0894841775 * value.y - 1.2914855480 * value.z;
  l = l * l * l;
  m = m * m * m;
  s = s * s * s;
  return vec3(
      4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
      -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
      -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s);
}

vec3 warmTemperatureShapeLinear(
    vec3 sourceLinear,
    vec3 adaptedLinear,
    float temperature) {
  if (temperature <= 0.0) return adaptedLinear;
  float sourceLuminance = max(0.0, luminance(sourceLinear));
  float blueBypass = temperatureBlueSceneWeight(sourceLinear);
  if (blueBypass >= 1.0) return adaptedLinear;
  float shadowWeight = 0.22 +
      0.78 * smoothstep(0.005, 0.10, sourceLuminance);
  float shapeWeight = shadowWeight * (1.0 - blueBypass);

  vec3 source = linearSrgbToOklab(sourceLinear);
  vec3 adapted = linearSrgbToOklab(adaptedLinear);
  vec2 delta = adapted.yz - source.yz;
  float goldenToe = smoothstep(0.0, 0.25, temperature) *
      (1.0 - smoothstep(0.30, 0.65, temperature));
  float highWarm = smoothstep(0.40, 0.85, temperature);
  float rotation = radians(-7.0 * goldenToe + 11.0 * highWarm);
  vec2 rotatedDelta = vec2(
      delta.x * cos(rotation) - delta.y * sin(rotation),
      delta.x * sin(rotation) + delta.y * cos(rotation));
  float highlightWeight = smoothstep(0.16, 0.62, sourceLuminance);
  float chromaScale = 1.0 -
      0.40 * highlightWeight * smoothstep(0.30, 0.80, temperature);
  return oklabToLinearSrgb(vec3(
      source.x + (adapted.x - source.x) * shapeWeight,
      source.yz + rotatedDelta * shapeWeight * chromaScale));
}

float luminance(vec3 value) {
  return 0.2126 * value.r + 0.7152 * value.g + 0.0722 * value.b;
}

float tone(float value, float weight, float amount, float strength) {
  float delta = clamp(clamp(amount / 100.0, -1.0, 1.0) * strength * weight,
      -0.95, 1.0);
  return delta >= 0.0
      ? value + (1.0 - value) * delta
      : value + value * delta;
}

vec3 applyLuminanceTone(
    vec3 value, float weight, float amount, float strength) {
  if (amount == 0.0 || weight == 0.0) {
    return value;
  }
  vec3 base = clamp(value, 0.0, 1.0);
  float baseLuminance = clamp01(luminance(base));
  float adjustedLuminance = clamp01(
      tone(baseLuminance, weight, amount, strength));
  if (baseLuminance <= 0.000001) {
    return base;
  }
  return base * (adjustedLuminance / baseLuminance);
}

float highlightToneWeight(float perceptualLightness) {
  return smoothstep(0.50, 0.92, clamp01(perceptualLightness));
}

// Highlights reserve one encoded code value at each edge before 8-bit export.
// This remains separate from the Tint/Temperature gamut map so their approved
// calibration is unchanged.
vec3 softHighlightGamutMapAtLuminance(vec3 value, float luminanceValue) {
  const float gamutFloor = 1.0 / 255.0;
  const float gamutCeiling = 254.0 / 255.0;
  if (value.r >= gamutFloor && value.r <= gamutCeiling &&
      value.g >= gamutFloor && value.g <= gamutCeiling &&
      value.b >= gamutFloor && value.b <= gamutCeiling) {
    return value;
  }
  float lightness = clamp(luminanceValue, gamutFloor, gamutCeiling);
  vec3 chroma = value - vec3(lightness);
  float boundaryScale = 1.0;
  if (chroma.r > 0.0) boundaryScale = min(boundaryScale, (gamutCeiling - lightness) / chroma.r);
  if (chroma.g > 0.0) boundaryScale = min(boundaryScale, (gamutCeiling - lightness) / chroma.g);
  if (chroma.b > 0.0) boundaryScale = min(boundaryScale, (gamutCeiling - lightness) / chroma.b);
  if (chroma.r < 0.0) boundaryScale = min(boundaryScale, (gamutFloor - lightness) / chroma.r);
  if (chroma.g < 0.0) boundaryScale = min(boundaryScale, (gamutFloor - lightness) / chroma.g);
  if (chroma.b < 0.0) boundaryScale = min(boundaryScale, (gamutFloor - lightness) / chroma.b);
  boundaryScale = clamp01(boundaryScale);
  float scale = boundaryScale *
      (1.0 - 0.16 * pow(1.0 - boundaryScale, 2.0));
  return clamp(vec3(lightness) + chroma * scale, gamutFloor, gamutCeiling);
}

vec3 applyHighlightTone(vec3 value, float amount) {
  if (amount == 0.0) {
    return value;
  }
  vec3 base = clamp(value, 0.0, 1.0);
  vec3 sourceLab = linearSrgbToOklab(srgbToLinear(base));
  float sourceLightness = clamp01(sourceLab.x);
  float weight = highlightToneWeight(sourceLightness);
  if (weight == 0.0 || sourceLightness <= 0.000001) {
    return value;
  }
  float normalizedAmount = clamp(amount / 100.0, -1.0, 1.0);
  float targetLightness = normalizedAmount < 0.0
      ? sourceLightness / (1.0 - normalizedAmount * 0.38 * weight)
      : sourceLightness + (1.0 - sourceLightness) * normalizedAmount * 0.30 * weight;
  float chromaScale = normalizedAmount < 0.0
      ? 1.0 - normalizedAmount * 0.14 * weight
      : 1.0 - normalizedAmount * 0.18 * weight;
  vec3 targetLinear = oklabToLinearSrgb(vec3(
      clamp01(targetLightness),
      sourceLab.y * chromaScale,
      sourceLab.z * chromaScale));
  vec3 target = vec3(
      linearToSrgbExtended(targetLinear.r),
      linearToSrgbExtended(targetLinear.g),
      linearToSrgbExtended(targetLinear.b));
  float targetLuminance = clamp01(luminance(target));
  return softHighlightGamutMapAtLuminance(
      target, targetLuminance);
}

vec3 rgbToHsv(vec3 value) {
  float maxValue = max(value.r, max(value.g, value.b));
  float minValue = min(value.r, min(value.g, value.b));
  float delta = maxValue - minValue;
  float h = 0.0;
  if (delta != 0.0) {
    if (maxValue == value.r) {
      h = mod((value.g - value.b) / delta, 6.0);
    } else if (maxValue == value.g) {
      h = (value.b - value.r) / delta + 2.0;
    } else {
      h = (value.r - value.g) / delta + 4.0;
    }
    h /= 6.0;
    if (h < 0.0) {
      h += 1.0;
    }
  }
  float s = maxValue == 0.0 ? 0.0 : delta / maxValue;
  return vec3(h, s, maxValue);
}

vec3 hsvToRgb(vec3 value) {
  if (value.g == 0.0) {
    return vec3(value.b);
  }
  float scaled = mod(value.r, 1.0) * 6.0;
  if (scaled < 0.0) {
    scaled += 6.0;
  }
  int index = int(floor(scaled));
  float fraction = scaled - float(index);
  float p = value.b * (1.0 - value.g);
  float q = value.b * (1.0 - value.g * fraction);
  float t = value.b * (1.0 - value.g * (1.0 - fraction));
  if (index == 0) return vec3(value.b, t, p);
  if (index == 1) return vec3(q, value.b, p);
  if (index == 2) return vec3(p, value.b, t);
  if (index == 3) return vec3(p, q, value.b);
  if (index == 4) return vec3(t, p, value.b);
  return vec3(value.b, p, q);
}

void main() {
  vec2 uv = (FlutterFragCoord().xy - uDestinationOrigin) / uDestinationSize;
  vec4 sampled = texture(uTexture, uv);
  float alpha = sampled.a;
  vec3 encoded = alpha > 0.0 ? sampled.rgb / alpha : vec3(0.0);

  vec3 sourceLinear = srgbToLinear(encoded) * uExposure;
  vec3 linear = sourceLinear;
  linear = vec3(
      dot(uTemperatureRow0, linear),
      dot(uTemperatureRow1, linear),
      dot(uTemperatureRow2, linear));
  if (uTemperatureBlueProtection != 0.0) {
    linear = temperatureBlueSkyProtectLinear(
        sourceLinear, linear, uTemperatureBlueProtection);
    linear = warmTemperatureShapeLinear(
        sourceLinear, linear, uTemperatureBlueProtection);
  }
  linear = vec3(
      dot(uTintRow0, linear),
      dot(uTintRow1, linear),
      dot(uTintRow2, linear));
  if (uTemperatureSoftGamut > 0.5 || uTintSoftGamut > 0.5) {
    linear = tintSoftGamutMapLinear(linear);
  }
  vec3 color = linearToSrgb(linear);

  float currentLuminance = clamp01(luminance(color));
  color = vec3(currentLuminance) +
      (color - vec3(currentLuminance)) * clamp(uSaturation, 0.0, 2.0);
  color = vec3(0.5) +
      (color - vec3(0.5)) * clamp(uContrast, 0.0, 2.0);

  float tonalLuminance = luminance(clamp(color, 0.0, 1.0));
  float shadows = 1.0 - smoothstep(0.15, 0.55, tonalLuminance);
  float whites = smoothstep(0.82, 1.0, tonalLuminance);
  float blacks = 1.0 - smoothstep(0.0, 0.18, tonalLuminance);
  color = applyHighlightTone(color, uHighlights);
  color = applyLuminanceTone(color, shadows, uShadows, 2.34);
  color = applyLuminanceTone(color, whites, uWhites, 0.78);
  color = applyLuminanceTone(color, blacks, uBlacks, 0.78);

  if (uHueTurns != 0.0) {
    vec3 hsv = rgbToHsv(clamp(color, 0.0, 1.0));
    hsv.r += uHueTurns;
    color = hsvToRgb(hsv);
  }

  fragColor = vec4(clamp(color, 0.0, 1.0) * alpha, alpha);
}
