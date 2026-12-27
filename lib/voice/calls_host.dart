import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart';

import 'friend_calls.dart' show FriendCalls;
import 'remote_call.dart' show RemoteCall;
import 'voice.dart' show VoiceSession;

/// Which call owns each connection, microphone and player.
mixin CallsHost implements Host {
  Core get running;
  FriendCalls? rings;
  @override
  void ringSend(String? to, String body) => rings?.send(to, body);
  @override
  void ringLeave(String room) => rings?.leave(room);
  @override
  void ringPlay(bool incoming, bool on) => rings?.play(incoming, on);
  @override
  void ringTake(CallChannel channel) => rings?.take(channel);
  @override
  void ringNote({required String friend, required CallLine line, required bool video}) => rings?.note(friend, line, video);

  RemoteCall? remote;
  @override
  void remoteSend(String packet, bool live) => remote?.send(packet, live);
  @override
  void remoteChange(RemoteCommand command, int value) => remote?.change(command, value);

  final _calls = <int, VoiceSession>{};
  int _nextCall = 0;

  int takeCall(VoiceSession session) {
    _calls[++_nextCall] = session;
    return _nextCall;
  }

  void forgetCall(int number) => _calls.remove(number);
  VoiceSession _call(int number) => _calls[number] ?? (throw const CoreRefusal('The call is over'));

  @override
  void callMedia(int call, MediaStep step) => _calls[call]?.act(step);
  @override
  void callSound(int call, CallSound sound) => _calls[call]?.play(sound);
  @override
  void callOver(int call, CallEnded why) => _calls[call]?.over(why);
  @override
  void callPeer({required int call, required int line, required PeerStep step, required String words}) => _calls[call]?.peer(line, step, words);
  @override
  void callSend({required int call, String? to, required Uint8List sealed}) => _calls[call]?.send(to, sealed);
  @override
  void callHeard({required int call, required String from, required String packet}) => _calls[call]?.heard(from, packet);
  @override
  Future<Uint8List> whisperSign(int call, Uint8List words) => _call(call).sign(words);
  @override
  Future<bool> whisperGate(int call, WhisperGate gate) => _call(call).whispers.gate(gate);
  @override
  Future<bool> whisperPlayer(int call, bool listen) => _call(call).whispers.player(listen);
  @override
  Future<Uint8List> whisperRead(int call) => _call(call).whispers.read();
  @override
  Future<bool> whisperPlay({required int call, required String from, required Uint8List pcm}) => _call(call).whispers.play(from, pcm);
}
