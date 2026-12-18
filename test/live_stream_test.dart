// Changing the theme or accent builds a new spectrum before the old one is
// disposed. The new one must keep receiving live frames (SK EQ 1.10.0 froze).

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pure_eq/ui/widgets/spectrum_visualizer.dart';

void main() {
  testWidgets('new listener keeps frames after the old one leaves',
      (tester) async {
    var listens = 0, cancels = 0;
    MockStreamHandlerEventSink? sink;
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('skeq/spectrum'),
      MockStreamHandler.inline(
        onListen: (_, s) {
          listens++;
          sink = s;
        },
        onCancel: (_) => cancels++,
      ),
    );

    final oldFrames = <dynamic>[], newFrames = <dynamic>[];
    final oldSub = liveSpectrumStream.listen(oldFrames.add);
    await tester.pump();
    final newSub = liveSpectrumStream.listen(newFrames.add); // theme change
    unawaited(oldSub.cancel()); // old screen disposed afterwards
    await tester.pump();

    sink!.success(Float32List.fromList([1]));
    await tester.pump();
    expect(newFrames, hasLength(1));
    expect((listens, cancels), (1, 0)); // native capture never stopped

    // Paused (window hidden): the last listener leaves → native stops;
    // shown again → it starts again.
    unawaited(newSub.cancel());
    await tester.pump();
    expect(cancels, 1);
    final again = <dynamic>[];
    final sub = liveSpectrumStream.listen(again.add);
    await tester.pump();
    sink!.success(Float32List.fromList([0]));
    await tester.pump();
    expect((listens, again.length), (2, 1));
    unawaited(sub.cancel());
    await tester.pump();
  });
}
