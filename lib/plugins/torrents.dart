/// Trusted host controls. These are never read from the package or shared
/// with its developer. The marketplace declaration has no executable slots.
library;

import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../art/app_icon.dart';

abstract final class TorrentsPlugin {
  static const adds = ['Select files and check free space', 'Set upload and download limits', 'Save a .torrent or copy a magnet link'];
  static const reaches = [
    PluginReach(Lucide.globe, 'Public BitTorrent network', 'Uses DHT for public v1 torrents, without trackers. Peers see your IP address. Downloads also upload pieces.'),
    PluginReach(Lucide.folder, 'Files you choose', 'Partial downloads stay in private storage. You decide when to publish completed files in Uplink.'),
    PluginReach(Lucide.pause, 'Stops when disabled', 'Pauses transfers on this computer. Files you saved stay in place.'),
  ];

  static const rates = [
    SettingOption('262144', '256 KiB/s'),
    SettingOption('1048576', '1 MiB/s'),
    SettingOption('10485760', '10 MiB/s'),
    SettingOption('0', 'Unlimited'),
  ];
  static const periods = [
    SettingOption('900', '15 minutes'),
    SettingOption('3600', '1 hour'),
    SettingOption('86400', '1 day'),
    SettingOption('604800', '7 days'),
  ];

  static const settings = [
    PluginSetting.heading(label: 'New transfers'),
    PluginSetting.choice(key: 'upload', label: 'Upload limit', icon: Lucide.hardDriveUpload, options: rates, choice: '1048576'),
    PluginSetting.choice(key: 'download', label: 'Download limit', icon: Lucide.download, options: rates, choice: '0'),
    PluginSetting.choice(key: 'duration', label: 'Seeding time', icon: Lucide.clock, options: periods, choice: '3600',
      hint: 'Used only when you choose to keep seeding a transfer.'),
  ];
}
