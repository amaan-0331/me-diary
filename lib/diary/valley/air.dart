import 'dart:math' as math;

/// What the sky was doing on a day, in amounts from 0 to 1. Only ever what was
/// kept with the entry: nothing is guessed from the time of year, which would
/// be wrong for half the world.
class Sky {
  const Sky({this.rain = 0, this.snow = 0, this.mist = 0, this.gloom = 0, this.wind = .5});

  final double rain, snow, mist, gloom, wind;

  static const clear = Sky();

  /// From an entry's weather (see EntryWeather.condition). None is clear.
  static Sky of(String? condition) => switch (condition) {
    'partly' => const Sky(gloom: .15, wind: .6),
    'cloudy' => const Sky(gloom: .6, mist: .1, wind: .7),
    'rain' => const Sky(rain: .75, gloom: .85, mist: .18, wind: .9),
    'storm' => const Sky(rain: 1, gloom: 1, mist: .28, wind: 1.7),
    'snow' => const Sky(snow: 1, gloom: .5, mist: .25, wind: .45),
    'fog' => const Sky(gloom: .45, mist: 1, wind: .2),
    _ => clear,
  };

  static Sky lerp(Sky a, Sky b, double k) {
    double m(double x, double y) => x + (y - x) * k;
    return Sky(rain: m(a.rain, b.rain), snow: m(a.snow, b.snow), mist: m(a.mist, b.mist), gloom: m(a.gloom, b.gloom), wind: m(a.wind, b.wind));
  }

  /// How different two skies are: the furthest apart of anything in them.
  double from(Sky o) => [rain - o.rain, snow - o.snow, mist - o.mist, gloom - o.gloom, wind - o.wind].fold(0.0, (a, d) => math.max(a, d.abs()));
}

/// The air in the valley: the breeze, and the weather of the day you're at.
/// It stirs when you do, carries on for a while after you've stopped, and
/// then settles, so a valley nobody touches is drawn no more.
class Air {
  /// Seconds of stirring so far: what everything that sways goes by.
  double time = 0;

  /// 0 when all is still, 1 when the air is moving.
  double stir = 0;

  /// How far the clouds have drifted: they slow down and stop with the rest.
  double drift = 0;

  /// 0 to 1: how near the birds have come. They take their time arriving, and
  /// are gone over the hills before all is still.
  double birds = 0;

  Sky sky = Sky.clear;

  /// How long since you last moved.
  double _quiet = double.infinity;

  static const _lasts = 8.0, _fades = 3.0;

  void wake() => _quiet = 0;

  /// All still, and the sky as it should be: nothing left to draw.
  bool resting(Sky to) => stir == 0 && identical(sky, to);

  void advance(double dt, Sky to) {
    time += dt;
    _quiet += dt;
    // Rain and snow are given a little longer: they're worth standing in.
    final lasts = _lasts + 6 * math.max(to.rain, to.snow);
    final want = _quiet < lasts ? 1.0 : 0.0, by = dt / (want > stir ? .8 : _fades);
    stir = want > stir ? math.min(want, stir + by) : math.max(want, stir - by);
    drift += dt * stir * (.6 + sky.wind);
    birds = math.min(birds + dt / 7, stir) * (1 - math.max(sky.rain, sky.snow));
    sky = sky.from(to) < .004 ? to : Sky.lerp(sky, to, 1 - math.exp(-dt / .7));
  }

  /// For someone who'd rather nothing moved: the light changes, and that's all.
  void still(Sky to) {
    stir = birds = 0;
    _quiet = double.infinity;
    sky = to;
  }

  /// How far something at a place leans, for each unit of its height.
  double lean(double x, double z) => stir == 0
      ? 0
      : stir * sky.wind * (math.sin(time * 1.6 + x * .21 + z * .13) + .45 * math.sin(time * 2.9 + x * .47 - z * .08) + .5);
}
