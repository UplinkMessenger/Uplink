import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/foundation.dart' show Uint8List, kIsWeb;
import 'package:flutter/widgets.dart';

import '../../art/app_icon.dart';
import '../../app_state.dart';
import '../../files/file_platform.dart';
import '../../files/files_model.dart' show SpaceFile;
import '../../files/file_kinds.dart';
import '../../files/received_file.dart';
import '../../sms.dart';
import '../common/common.dart';
import '../plugins_page/torrents.dart' show openTorrents, torrentsEnabled;
import 'picture_overlay.dart';
import 'received_file_ui.dart';

/// Opening uses the original viewer and its received-file checks. Resolving
/// the full asset can involve a download, so only do it on an explicit action.
void mediaMenu(
  BuildContext context, {
  required String name,
  required Future<String?> Function() resolve,
  VoidCallback? open,
  String? local,
  String? mime,
  bool received = false,
  bool picture = false,
  bool playable = false,
  bool playing = false,
}) {
  final filename = SpaceFile.cleanName(name);
  final app = AppState.maybeOf(context);
  Future<void> withFile(Future<String?> Function(String path) action) async {
    try {
      final path = local ?? await resolve();
      if (!context.mounted) return;
      if (path == null) {
        toast(context, 'File unavailable');
        return;
      }
      final result = await action(path);
      if (context.mounted && result != null) toast(context, result);
    } catch (_) {
      if (context.mounted) toast(context, 'Could not read this file');
    }
  }

  showChoices(
    context,
    title: filename,
    choices: [
      if (open != null)
        Choice(
          playing
              ? 'Pause'
              : playable
              ? 'Play'
              : 'Open',
          playing
              ? Lucide.pause
              : playable
              ? Lucide.play
              : Lucide.externalLink,
          open,
        ),
      if (picture && FilePlatform.canCopyPicture)
        Choice(
          'Copy image',
          Lucide.copy,
          () => withFile((path) async => await FilePlatform.copyPicture(path, filename) ? 'Picture copied' : 'Could not copy the picture'),
        ),
      if (FilePlatform.canSave)
        Choice(
          picture ? 'Save image' : 'Save file',
          Lucide.download,
          () => withFile((path) async {
            if (received && !kIsWeb) await markFromInternet(path);
            return FilePlatform.save(path, filename, mime ?? FileKind.mimeOf(filename));
          }),
        ),
      if (local != null && FilePlatform.canReveal) Choice('Reveal in folder', Lucide.folder, () => FilePlatform.reveal(local)),
      if (app != null && torrentsEnabled(app) && core.torrentMetadataFile(filename))
        Choice('Add torrent', Lucide.magnet, () => withFile((path) async {
          if (received) await markFromInternet(path);
          if (context.mounted && torrentsEnabled(app)) await openTorrents(context, torrentPath: path);
          return null;
        })),
      copyChoice('Copy file name', filename),
      ?MessageMenuScope.more(context),
    ],
  );
}

/// A missing sticker or a revoked photo permission should leave the draft intact.
Future<void> _preview(BuildContext context, Future<Uint8List?> Function() read, {String? name}) async {
  Uint8List? bytes;
  try {
    bytes = await read();
  } catch (_) {
    // The platform can return no data or raise an error for an unavailable photo.
  }
  if (!context.mounted) return;
  if (bytes == null || bytes.isEmpty) return toast(context, 'Preview unavailable');
  await showPictureOverlay(context, bytes: bytes, name: name);
}

/// Pack stickers and downloaded stickers use their original image bytes.
Widget stickerTarget(BuildContext context, {required String name, required Future<Uint8List> Function() bytes, required Widget child}) {
  return MenuTarget(
    focusable: true,
    open: () => mediaMenu(
      context,
      name: name,
      picture: true,
      resolve: () async => pictureFile(await bytes()),
      open: () => _preview(context, bytes, name: name),
    ),
    child: child,
  );
}

Widget draftAttachment(BuildContext context, String path, VoidCallback remove, Widget child) {
  final route = core.chatFileRoute(path: path, mime: FileKind.mimeOf(path), open: FilePlatform.canOpen);
  final content = route.content, picture = route.picture;
  return MenuTarget(
    focusable: true,
    open: () => showChoices(
      context,
      choices: [
        if (route.preview)
          Choice('Preview', Lucide.eye, () async {
            if (content) {
              await _preview(context, () => Sms.instance.photo(path));
            } else if (picture) {
              await showPictureOverlay(context, path: path);
            } else {
              await openReceivedFile(context, path, null, mine: true);
            }
          }),
        Choice('Remove attachment', Lucide.x, remove),
      ],
    ),
    child: child,
  );
}
