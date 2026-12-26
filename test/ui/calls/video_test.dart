import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/sms.dart';

// Which videos came small, as the conversation says under them (lib/ui/calls/video.dart).

void main() {
  test('small is what a phone makes of a video to send it as a picture message', () {
    expect(const VideoPreview(videoWidth: 320, videoHeight: 240).small, isTrue);
    expect(const VideoPreview(videoWidth: 176, videoHeight: 144).small, isTrue);
    expect(const VideoPreview(videoWidth: 240, videoHeight: 320).small, isTrue, reason: 'filmed upright');
    expect(const VideoPreview(videoWidth: 640, videoHeight: 360).small, isTrue);
    expect(const VideoPreview(videoWidth: 640, videoHeight: 480).small, isFalse);
    expect(const VideoPreview(videoWidth: 1280, videoHeight: 720).small, isFalse);
    expect(const VideoPreview(videoWidth: 1080, videoHeight: 1920).small, isFalse);
    expect(const VideoPreview().small, isFalse, reason: 'not known is not small');
    expect(VideoPreview.from(const {'videoWidth': 320, 'videoHeight': 240}).small, isTrue);
    expect(VideoPreview.from(const {'millis': 5000}).small, isFalse, reason: 'a phone or a Mac from before it said');
  });
}
