# dave-go v0.6.0, patched for Uplink's Discord helper

A copy of github.com/thomas-vilte/dave-go v0.6.0 (Apache License 2.0, LICENSE), its tests left out, used through a
`replace` in ../../go.mod. The first patch is in session/mls.go (`joinGroupLocked`, `joinOverPlaceholderLocked`):

On Discord's external sender package dave-go makes a group of its own under the channel's id (DAVE names a group by
its channel). A newcomer to a channel that already has people in it is then welcomed into their group, under the same
id, and mls-go refuses a Welcome whose group id is already taken (`mls: group already exists`), so the join failed
and no one's sound could be opened. dave-go's own tests make the welcoming group under another id, so they never met
it. The patch, on that error alone, saves the local group's state, forgets it, joins the Welcome, and puts the local
group back if the join still fails.

The second patch enables the existing VP8 range calculation in codecs/codecs.go and maps a VP8 SSRC
in session/session.go. The encryptor still rejects H264, H265, AV1 and VP9. VP8 uses one counter step per
complete frame, sharing the session counter with Opus. The Discord helper's voice_video_test.go covers
DAVE with multi-packet frames in both directions.

Revisit these changes when upgrading dave-go.
