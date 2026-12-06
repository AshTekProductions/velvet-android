import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velvet/resonance/resonance_bridge.dart';
import 'package:velvet/resonance/resonance_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('several visualisers share one native subscription; one leaving does not stop the others', () async {
    const EventChannel channel = EventChannel('velvet/resonance/visual');
    int listens = 0;
    int cancels = 0;
    MockStreamHandlerEventSink? sink;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          channel,
          MockStreamHandler.inline(
            onListen: (Object? _, MockStreamHandlerEventSink s) {
              listens++;
              sink = s;
            },
            onCancel: (Object? _) {
              cancels++;
              sink = null;
            },
          ),
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(channel, null),
    );

    final MethodChannelResonanceBridge bridge = MethodChannelResonanceBridge();
    final List<VisualFrame> tab = <VisualFrame>[];
    final List<VisualFrame> nowPlaying = <VisualFrame>[];
    final StreamSubscription<VisualFrame> a = bridge.visualFrames.listen(
      tab.add,
    );
    await pumpEventQueue();
    final StreamSubscription<VisualFrame> b = bridge.visualFrames.listen(
      nowPlaying.add,
    );
    await pumpEventQueue();
    expect(listens, 1);

    await a.cancel(); // the Resonance tab is covered by Now Playing
    await pumpEventQueue();
    expect(cancels, 0);
    sink!.success(<Object?, Object?>{'positionMs': 1000, 'kickOnset': true});
    await pumpEventQueue();
    expect(nowPlaying, hasLength(1));
    expect(nowPlaying.single.kickOnset, isTrue);

    await b.cancel();
    await pumpEventQueue();
    expect(cancels, 1, reason: 'stops natively once nobody listens');
  });
}
