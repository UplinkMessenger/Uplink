/// Files UI and navigation available to other features. Code that only needs
/// a file record or a transfer should import files_model.dart or chat_uploads.dart.
library;

export 'ui/file_actions.dart' show askFileWords;
export 'ui/file_badge.dart' show FileBadge;
export 'ui/file_preview.dart' show openSpaceFile;
export 'ui/files_screen.dart' show FilesHost, FilesSpaceScreen;
export 'ui/folder_sync_entry.dart' show pickSyncFolder;
export 'ui/held_picture.dart' show HeldPicture;
export 'ui/my_files.dart' show MyFilesScreen, myFilesHere, openMyFiles;
export 'ui/settings_cache.dart' show fileCacheSettings;
export 'ui/share_in.dart' show FilesShareIn;
