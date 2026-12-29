import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../provider.dart';

class ObsProvider extends LiveProvider {
  const ObsProvider({this.timeout = const Duration(seconds: 5)});
  final Duration timeout;

  @override
  String get id => 'obs';
  @override
  String get name => 'OBS';
  @override
  String get publisher => 'matt';
  @override
  String get version => '1.1.0';
  @override
  String get reachTitle => 'Read local status on this computer';
  @override
  String get reachDetail => 'Uplink connects only to the local application and can show reminders. It cannot change your stream.';
  @override
  String get programHash => 'cd62fefd065edc91983acc33f8c111b1b368a7499433904908a4bde0d867e42b';
  @override
  LiveAccess get access => LiveAccess.local;
  @override
  bool get desktopOnly => true;
  @override
  String get instructions =>
      'In OBS, open Tools, then WebSocket Server Settings. Enable the server and authentication. Use the WebSocket password, never your stream key.';
  @override
  List<LiveField> get fields => const [LiveField('port', 'Port', initial: '4455'), LiveField('password', 'WebSocket password', secret: true)];

  @override
  String? validate(Map<String, String> fields) {
    final port = fields['port'] ?? '';
    if (!RegExp(r'^[1-9]\d{0,4}$').hasMatch(port) || int.parse(port) > 65535) {
      return 'Enter a port from 1 to 65535.';
    }
    if ((fields['password'] ?? '').trim().isEmpty) return 'Enter the OBS WebSocket password.';
    return null;
  }

  @override
  LiveSession create() => _ObsSession(this);
}

enum _StreamState { waiting, live, ended }

class _ObsSession extends LiveSession {
  _ObsSession(this.provider);
  final ObsProvider provider;
  static const _pollInterval = Duration(seconds: 2);
  static const _disconnected = LiveView('Disconnected');
  _ObsConnection? _connection;
  Future<LiveView>? _pending;
  bool _closed = false, _acknowledged = false;
  _StreamState _stream = _StreamState.waiting;
  String? _liveStatus;

  LiveView _live(String status) => LiveView(
    status,
    rows: [
      if (!_acknowledged)
        const LiveRow('Silence notifications now', detail: 'Turn on Do Not Disturb and check in-app sounds.')
      else
        const LiveRow('Reminder dismissed for this stream'),
    ],
    actions: [if (!_acknowledged) const LiveAction('acknowledge', 'Dismiss reminder')],
    next: _pollInterval,
  );

  @override
  Future<LiveView> act(LiveContext host, String action) async {
    if (_closed || !host.active) return _disconnected;
    if (action == 'acknowledge' && _liveStatus != null) {
      _acknowledged = true;
      return _live(_liveStatus!);
    }
    return poll(host);
  }

  @override
  Future<LiveView> poll(LiveContext host) {
    if (_closed || !host.active) return Future.value(_disconnected);
    // A manual retry and the scheduled refresh can coincide. Share one read.
    return _pending ??= _poll(host).whenComplete(() => _pending = null);
  }

  Future<LiveView> _poll(LiveContext host) async {
    final port = host.field('port');
    final error = provider.validate({'port': port, 'password': host.field('password')});
    if (error != null) throw LiveFailure(error);
    final connection = _connection ??= _ObsConnection(int.parse(port));
    final _Status status;
    try {
      status = await connection.read(host).timeout(provider.timeout);
    } catch (error) {
      _connection = null;
      _liveStatus = null;
      await connection.close();
      if (_closed || !host.active) return _disconnected;
      if (error is LiveFailure) rethrow;
      return const LiveView(
        'Unknown',
        rows: [LiveRow('Cannot reach OBS', detail: 'Check the server and port. Keep notifications silent until you confirm the stream has stopped.')],
        actions: [LiveAction('retry', 'Retry now')],
        next: Duration(seconds: 5),
      );
    }
    if (_closed || !host.active) return _disconnected;
    _liveStatus = null;
    if (status.reconnecting) {
      return const LiveView(
        'Reconnecting',
        rows: [LiveRow('Keep notifications silent', detail: 'OBS may resume streaming.')],
        next: _pollInterval,
      );
    }
    // A lost connection is ambiguous. Only a confirmed idle output rearms
    // the reminder, so reconnecting during a stream never repeats the toast.
    if (!status.active) {
      if (_stream == _StreamState.live) _stream = _StreamState.ended;
      _acknowledged = false;
      return LiveView(
        'Idle',
        rows: [if (_stream == _StreamState.ended) const LiveRow('Stream stopped', detail: 'Restore notifications when ready.')],
        next: _pollInterval,
      );
    }
    if (_stream != _StreamState.live) {
      _stream = _StreamState.live;
      host.alert('OBS is live. Silence notifications now.');
    }
    final seconds = status.duration ~/ 1000;
    final elapsed = [seconds ~/ 3600, seconds ~/ 60 % 60, seconds % 60].map((n) => n.toString().padLeft(2, '0')).join(':');
    final label = 'Live · $elapsed';
    _liveStatus = label;
    return _live(label);
  }

  @override
  Future<void> close() async {
    _closed = true;
    await _connection?.close();
    _connection = null;
  }
}

typedef _Status = ({bool active, bool reconnecting, int duration});

/// OBS WebSocket v5, RPC 1. Subscribe to no events (including recording
/// filenames). GetStreamStatus is the only request after identification.
class _ObsConnection {
  _ObsConnection(this.port);
  final int port;
  HttpClient? _client;
  WebSocket? _socket;
  StreamIterator<dynamic>? _frames;
  bool _closed = false;
  int _sequence = 0;

  static String _digest(String text) => base64Encode(sha256.convert(utf8.encode(text)).bytes);

  void _check(LiveContext host) {
    if (_closed || !host.active) throw const LiveFailure('Disconnected');
  }

  Future<void> _connect(LiveContext host) async {
    // WebSocket.connect can follow HTTP redirects. Permit exactly one HTTP
    // upgrade and pin even the underlying socket to the selected local port.
    var requested = false;
    final client = _client = HttpClient()
      ..findProxy = (uri) {
        if (requested || uri.scheme != 'http' || uri.host != '127.0.0.1' || uri.port != port) {
          throw const LiveFailure('OBS must be running on this computer.');
        }
        requested = true;
        return 'DIRECT';
      }
      ..connectionFactory = (_, _, _) => Socket.startConnect(InternetAddress.loopbackIPv4, port);
    final socket = await WebSocket.connect('ws://127.0.0.1:$port', customClient: client, compression: CompressionOptions.compressionOff);
    if (_closed || !host.active) {
      await socket.close();
      throw const LiveFailure('Disconnected');
    }
    _socket = socket;
    _frames = StreamIterator(socket);
    final hello = await _receive(0);
    _check(host);
    if (hello['authentication'] == null) throw const LiveFailure('Enable authentication in OBS WebSocket Server Settings.');
    if (hello case {
      'rpcVersion': 1,
      'authentication': {'salt': final String salt, 'challenge': final String challenge},
    } when salt.isNotEmpty && challenge.isNotEmpty) {
      final secret = _digest(host.field('password') + salt);
      _send(1, {'rpcVersion': 1, 'eventSubscriptions': 0, 'authentication': _digest(secret + challenge)});
    } else {
      throw const LiveFailure('Check that OBS WebSocket v5 is enabled.');
    }
    final identified = await _receive(2);
    if (identified['negotiatedRpcVersion'] != 1) throw const LiveFailure('Check that OBS WebSocket v5 is enabled.');
  }

  void _send(int op, Map<String, Object> data) => _socket!.add(jsonEncode({'op': op, 'd': data}));

  Future<Map<String, dynamic>> _receive(int expected) async {
    final frames = _frames!;
    if (!await frames.moveNext()) {
      if (_socket?.closeCode == 4009) throw const LiveFailure('OBS rejected the WebSocket password.');
      throw const SocketException('Disconnected');
    }
    final frame = frames.current;
    if (frame is String && frame.length <= 16384) {
      if (jsonDecode(frame) case {'op': final int op, 'd': final Map<String, dynamic> data} when op == expected) return data;
    }
    throw const FormatException();
  }

  Future<_Status> read(LiveContext host) async {
    if (_socket == null) await _connect(host);
    _check(host);
    final id = (++_sequence).toString();
    _send(6, {'requestType': 'GetStreamStatus', 'requestId': id});
    final reply = await _receive(7);
    if (reply case {
      'requestType': 'GetStreamStatus',
      'requestId': final String request,
      'requestStatus': {'result': true},
      'responseData': {'outputActive': final bool active, 'outputReconnecting': final bool reconnecting, 'outputDuration': final int duration},
    } when request == id && duration >= 0) {
      return (active: active, reconnecting: reconnecting, duration: duration);
    }
    throw const FormatException();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _client?.close(force: true);
    try {
      await _frames?.cancel();
      await _socket?.close();
    } on IOException {
      // A lost socket may already have closed while the poll was in flight.
    }
  }
}
