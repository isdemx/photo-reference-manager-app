import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage/mini_slider_widget.dart';

void main() {
  test('slider has a small magnetic zone around its neutral value', () {
    double snap(double value) => magnetizeMiniSliderValue(
          value: value,
          min: -100,
          max: 100,
          divisions: 200,
          centerValue: 0,
        );

    expect(snap(-1.4), 0);
    expect(snap(1.4), 0);
    expect(snap(-2), -2);
    expect(snap(2), 2);
  });

  test('exposure uses a proportional neutral magnetic zone', () {
    double snap(double value) => magnetizeMiniSliderValue(
          value: value,
          min: -5,
          max: 5,
          divisions: 1000,
          centerValue: 0,
        );

    expect(snap(.07), 0);
    expect(snap(-.07), 0);
    expect(snap(.1), .1);
  });
}
