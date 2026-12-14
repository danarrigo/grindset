import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/ui/focus_screen.dart';

void main() {
  test('the leading figure of a Focus fact is split out for highlighting', () {
    expect(factFigure('4 min left · 4 earned today'), (
      '4 min left',
      ' · 4 earned today',
    ));
    expect(factFigure('20 min focused · 1 session'), (
      '20 min focused',
      ' · 1 session',
    ));
    expect(factFigure('1 hr 5 min focused'), ('1 hr 5 min focused', ''));
  });

  test('facts with nothing to count keep their plain color', () {
    expect(factFigure('0 min · focus 5 more min to earn 1'), (
      '',
      '0 min · focus 5 more min to earn 1',
    ));
    expect(factFigure('No focus yet'), ('', 'No focus yet'));
  });
}
