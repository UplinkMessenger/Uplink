# Whispers in a group call

Hold a participant’s avatar and wait for **Mic to [name] only** before speaking. Release to return. Both participants keep hearing the room. The listener can hold the sender’s avatar to reply, including while the sender is still holding. The participant menu’s **Whisper** action and the avatar’s accessibility action start a hands-free turn. **Stop** ends it.

The listener’s room mic also closes during private playback to keep speaker echo out of the room. If the other person is still whispering when you release, your mic stays off until their playback ends. Muting, deafening and moderator restrictions take precedence. Whispers do not unmute you. A cancelled gesture or an interrupted hold requires **Return** before the room mic can reopen.

## Routing

- On pointer down, disable the shared WebRTC track and close the capture gate. A hold needs a connected peer, a hub with one-recipient delivery, a signed key for this call, a ready listener and a working capture hook. Failure keeps the room path closed until release. A lost acknowledgement ends the turn.
- Each join signs a fresh public key with the hub identity. Control and 16 kHz mono PCM packets use Uplink’s directed encryption inside the normal room envelope. Only the chosen participant’s current call has the receiving key. These packets use the hub’s one-recipient operation and are never kept for later delivery.
- On macOS, iOS and Android the native gate runs inside the WebRTC capture callback before voice effects, recording and caption taps. It replaces the room samples with silence. Apple devices can resume hardware capture behind this gate once it has supplied a private block. Android keeps the room track disabled. Unsupported builds and routes show unavailability.
- Playback uses a separate output-only player. A listener sharing system sound cannot receive a whisper. The private player never enters the room’s remote track list or recorder. Scribe works from the room recording’s tracks. Switching audiences clears queued capture, invalidates pending reads and waits for private playout to stop. The gate also discards a tail counted in actual capture blocks.

## Verification

`flutter test test/ui/calls/whispers_test.dart` needs a host C compiler and pthreads. It runs the production capture gate with synthetic samples, three in-memory call sessions, the recording mixer, mocked platform channels and a Flutter call grid. It does not exercise hardware capture or an actual relay.

Before shipping, use three test devices in an isolated call with recording consent and live captions enabled. Repeat with speakerphones, wired headphones and Bluetooth.

1. Speak distinct public markers before and after each hold. Speak another marker during setup, a private phrase after the cue and another marker immediately on release. Verify that the third device receives only the public markers. Confirm that the other two still hear the third participant.
2. Reply while the original hold continues, then release in both orders. Check the audience cues, room mix, individual recorded tracks, captions and generated transcript. Repeat with the recorder started mid-whisper.
3. Cancel a hold, background the app, disconnect the target, lose the relay and try an older client. Verify that no held speech returns to the room and that a previously muted mic remains muted. Repeat using the participant menu and a screen reader.
