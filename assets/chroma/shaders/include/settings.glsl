#ifndef CHROMA_SETTINGS
#define CHROMA_SETTINGS

// Chroma settings / Настройки Chroma
// Edit values here, save, then press F3+T in Minecraft.
// Измените значения здесь, сохраните файл и нажмите F3+T в Minecraft.

// Shadows / Тени: 0 off / выкл., 1 on / вкл.
#define CHROMA_SHADOWS_ENABLED 1
// Lighting only. Scene colour, depth, particles, glow and the hand stay native.
// Шаг сетки влияет только на свет. Значение 1 даёт полный расчёт.
// Если нужен полный расчёт, задайте CHROMA_NATIVE_UP_TO от 1 до 128.
// Стандартная сетка освещения при 1–2 лампах 2×2, при 3–8 лампах 2×3,
// при 9–16 лампах 3×3, при 17–47 лампах 4×4, далее 5×5. Цвет остаётся исходным.
#define CHROMA_NATIVE_UP_TO 0
#define CHROMA_FEW_MAX 2
#define CHROMA_FEW_STRIDE 2
#define CHROMA_DETAIL_MAX 8
#define CHROMA_LIGHT_SCALE 2
#define CHROMA_LIGHT_SCALE_Y 3
#define CHROMA_MID_STRIDE 4
#define CHROMA_DENSE_FROM 48
#define CHROMA_DENSE_SCALE 5

// Source radius, penumbra weight, filter taps and the first dense-only count.
// Model silhouettes use native depth. Their shading follows the light grid.
// Радиус излучателя в блоках, сила полутени 0..1 и число проб 1..16.
// В Soft фильтр ближних источников работает и при 128 лампах.
// При 17–32 источниках вдали от камеры полутень постепенно упрощается.
// Полный фильтр сохраняется в пределах 8 блоков. Переход заканчивается на 13 блоках.
#define CHROMA_LITE_RADIUS 0.35
#define CHROMA_LITE_SOFTNESS 1.0
#define CHROMA_LITE_TAPS 16
#define CHROMA_LITE_LIMIT 129

// 1..16 lamps normally get 128² rays, then 64². At 33 or more, limit
// angular density by light radius while keeping each atlas slot fixed.
// С 33 ламп размер активной области зависит от дальности света.
// 8 направлений на блок дальности. Размер чётный, от 24 до 64.
#define CHROMA_HIGH_UP_TO 16
#define CHROMA_HIGH_RES 128
#define CHROMA_RAYS_PER_BLOCK 8.0

// Pixelated light and shadows / Пикселизация света и теней.
#define CHROMA_SHADOW_PIXELATE 1
#define CHROMA_SHADOW_PIXELS_PER_BLOCK 16

// Normal maps / Карты нормалей. Strength / сила: 0.0 flat / плоско, 1.0 normal.
#define CHROMA_NORMAL_MAPS 1
#define CHROMA_NORMAL_STRENGTH 1.0

// Local lamp halo / Ореол лампы. Radius in blocks / Радиус в блоках.
#define CHROMA_GLOW_ENABLED 1
#define CHROMA_GLOW_RADIUS 0.35
#define CHROMA_GLOW_STRENGTH 0.04
// 0.5 sharper / чётче, 1.0 current / текущий, 2.0 softer / мягче. Range 0.01..2.0.
#define CHROMA_GLOW_SOFTNESS 1.0

// Hemisphere flicker / Мерцание полусферы: amount 0.0 disables / отключает.
#define CHROMA_FLICKER_AMOUNT 0.12
#define CHROMA_FLICKER_SPEED 0.9

// Advanced appearance / Дополнительные настройки внешнего вида.
// All lamp radii multiplier / Множитель радиуса всех ламп.
#define CHROMA_RADIUS_GAIN 1.0
// Overall light and halo intensity / Общая интенсивность света и ореола.
#define INTENSITY_GAIN 70.0
// Surface lighting strength / Сила освещения поверхностей.
#define LIGHT_STRENGTH 0.3
// Film-like brightness compression: 0 off, 1 on / Сжатие яркости: 0 выкл., 1 вкл.
#define ENABLE_ACES 1
// Colour preservation after compression: 0..1 / Сохранение цвета при сжатии: 0..1.
#define TONE_SAT 0.6
// Maximum coloured-light boost / Максимальное усиление цветного света.
#define LOOK_CORE 4.0
// Energy needed for full lighting: higher = subtler / Больше = слабее эффект света.
#define LOOK_FULL_LUM 3.0
// Fraction of radius before fading begins: 0..1 / Доля радиуса до спада света: 0..1.
#define FALLOFF_CORE 0.15
// Cone angle cosines: inner > outer / Косинусы углов конуса: inner > outer.
#define SPOT_COS_INNER 0.95
#define SPOT_COS_OUTER 0.88
#define SPOT_NARROW_COS_INNER 0.985
#define SPOT_NARROW_COS_OUTER 0.96
#define SPOT_WIDE_COS_INNER 0.88
#define SPOT_WIDE_COS_OUTER 0.74
// Hemisphere edge softness: higher = softer / Мягкость края полусферы: больше = мягче.
#define DOME_EDGE 0.25

#endif
