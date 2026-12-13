part of '../fushi_stremio.dart';

typedef _Cancel = Void Function(Uint64, Uint64);

/// The native pointer never leaves its worker. The only cross-thread call
/// signals a watch channel by numeric ID, even during a long resource fetch.
void _worker((SendPort, String?) args) {
  final (out, path) = args;
  try {
    final dylib = DynamicLibrary.open(
      path ??
          (Platform.isWindows
              ? 'fushi_stremio.dll'
              : Platform.isMacOS
              ? 'libfushi_stremio.dylib'
              : 'libfushi_stremio.so'),
    );
    final open = dylib
        .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
          'fs_open',
        );
    final call = dylib
        .lookupFunction<
          Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>),
          Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>)
        >('fs_call');
    final release = dylib
        .lookupFunction<
          Void Function(Pointer<Utf8>),
          void Function(Pointer<Utf8>)
        >('fs_free');
    final close = dylib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('fs_close');
    final cancel = dylib.lookup<NativeFunction<_Cancel>>('fs_cancel').address;
    final handle = open();
    if (handle == nullptr) {
      out.send(null);
      return;
    }
    final input = ReceivePort();
    out.send((input.sendPort, cancel));
    input.listen((dynamic request) {
      if (request == null) {
        close(handle);
        input.close();
        out.send(null);
        return;
      }
      try {
        final bytes = jsonEncode(request).toNativeUtf8();
        try {
          final response = call(handle, bytes);
          if (response == nullptr) throw const FormatException();
          try {
            out.send(jsonDecode(response.toDartString()));
          } finally {
            release(response);
          }
        } finally {
          malloc.free(bytes);
        }
      } catch (_) {
        out.send({'error': 'bridge'});
      }
    });
  } catch (_) {
    out.send(null);
  }
}

final class _Bridge {
  _Bridge(this.path);
  final String? path;
  final _port = ReceivePort();
  late final _messages = StreamIterator<dynamic>(_port);
  SendPort? _sender;
  int _id = 0, _generation = 0;
  late void Function(int, int) _signal;

  Future<void> start() async {
    await Isolate.spawn(_worker, (
      _port.sendPort,
      path,
    ), onExit: _port.sendPort);
    if (!await _messages.moveNext() || _messages.current == null) {
      _port.close();
      throw const StremioException('native');
    }
    final (sender, address) = _messages.current as (SendPort, int);
    _sender = sender;
    _signal = Pointer<NativeFunction<_Cancel>>.fromAddress(
      address,
    ).asFunction<void Function(int, int)>();
    final result = await invoke({'op': 'init'}) as _Json;
    if (result['abi'] != 1) throw const StremioException('abi');
    _id = result['id'];
  }

  Future<dynamic> invoke(_Json request) async {
    if (_sender == null) throw const StremioException('closed');
    _sender!.send(request);
    if (!await _messages.moveNext() || _messages.current == null)
      throw const StremioException('closed');
    final response = _messages.current as _Json;
    if (response['error'] != null)
      throw StremioException(response['error'] as String);
    return response['data'];
  }

  void cancel() {
    _generation++;
    if (_id != 0) _signal(_id, _generation);
  }

  Future<void> close() async {
    _id = 0;
    if (_sender != null) {
      _sender!.send(null);
      _sender = null;
      await _messages.moveNext();
    }
    _port.close();
  }
}
