# Chat map summary audit

The map can show a section immediately, even when the device has no model.
Its color comes from the messages. A model answer can replace the text of
that section without repainting other subjects in different colors.

## What went wrong

| Symptom | Cause | Change |
| --- | --- | --- |
| Brackets flashed through several colors | The palette depended on which summaries had finished. A newly named section could renumber several others. | Group the source messages before the first paint. Reuse palette slots by opening message ID as history loads. Use one color for the bracket, map, outline and collapsed chevron. |
| A fold said little more than “hey” | The opening message alone was a poor substitute for a summary. The model also needed to know that the opening would be hidden. | Show attributed excerpts while waiting, when summaries are off or when an answer fails checks. Prefer the subject and a reply, correction or open question. Mark generated text with a sparkle. |
| A correction or answer went missing | A display excerpt cut off long messages at 200 characters. A soft five-minute boundary could separate a question and reply. | Keep both ends of long messages. Keep the reply with the question when there is room. Preserve hard boundaries, bookmarks and saved folds. |
| A request became a commitment | A trailing reaction could obscure the last question. A small model could supply its own answer. | Check the final substantive line. Ask for the speaker and request. Reject an explicit English “X asks” attribution that conflicts with the speaker. |
| An invented time looked authoritative | The UI accepted fluent prose without checking details against the source. | Compare numeric values, AM/PM and common English day references with message bodies. Reject unsupported details, simulated speaker quotes, common model disclaimers and summaries that lose every key term in a final “until”, “unless” or “only if” clause. |

## Where the work happens

1. [ChatMapData](../../lib/topics/chat_map_data.dart) separates message text from events and file previews. Blocked speech stays out of the model input and fallback excerpts.
2. [ChatTopics](../../lib/topics/chat_topics.dart) builds sections before any model calls. Recent sections with the same dominant repeated word share a group. A tie requires the same set of leading words. A one-message section can match by its full set of significant words. The [rail](../../lib/ui/chat/chat_rail.dart) remembers colors for the current chat while openings stay loaded. The eight colors repeat in longer histories.
3. The open chat considers whole sections in the latest 400 messages. Background preparation uses the newest 20. Each request needs four spoken messages or at least two with 300 characters of transcript. Each body gets up to 900 graphemes from a shared 3,200-grapheme budget, plus separators and speaker labels. A long message can still lose details in the middle.
4. [LocalAi](../../lib/ai/local_ai.dart) routes the transcript to the selected on-device model. Qwen and Apple receive the [map instructions](../../lib/ai/summary_prompt.dart). Android's system summarizer receives the transcript alone. All three use the same answer checks. Dashboard summaries retain their own prompt.
5. The [map cache](../../lib/topics/chat_map_store.dart) keys a summary by version, model, chat and exact input. Version 3 regenerates earlier summaries on demand. Fold membership and bookmarks use separate keys. The [outline and folded row](../../lib/ui/chat/chat_rail_topics.dart) use the same excerpts when there is no accepted answer.

## Local model check

I ran Qwen2.5 1.5B locally on 11 synthetic English and Spanish exchanges, including the [four recurring-topic sections](../../test/support/topic_chat.dart). These examples also informed prompt selection, so they cannot establish an independent accuracy rate. No personal chat history was used.

| Exchange | Earlier behavior | Result in the final run |
| --- | --- | --- |
| Library at 4 changed to a café at 5:30 | Described a change of time but omitted the new time | Named the café and 5:30, but added an unsupported thank-you |
| Cake pickup offered, candles requested, then an emoji | Claimed the reader would bring both | Quoted Maya's request after the model attributed it to the wrong person |
| A show was cancelled after Tom bought tickets | Said Tom cancelled the show | Distinguished the cancellation from Tom's refund request |
| A deployment required QA sign-off | Mentioned only the certificate | Quoted Raj's restriction when it fell outside the shortened recap |
| Dinner changed from seven to eight in Spanish | Added PM and switched to English | Quoted the original question and “A las ocho mejor.” |

Six generated summaries passed the checks and five sections used excerpts. Passing the checks does not guarantee accuracy. The café example illustrates how the small model can invent a social detail. A spelled-out number converted to digits can trigger this conservative fallback. A number that appears elsewhere in the transcript can still be attached to the wrong fact. The English checks cannot validate meaning, speaker intent or all languages. Apple and Android system generation still need device testing.

## Regression coverage

- [Section and recap tests](../../test/topics/chat_topics_test.dart) cover boundaries, filtered speech, long corrections, invented details, attribution and final conditions.
- [Rail tests](../../test/ui/chat/chat_rail_test.dart) hold four answers, release them one at a time with identical wording and a missing result, then load older history. The original section colors must survive each step.
- [Prompt tests](../../test/ai/qwen_test.dart) exercise reactions and separate map and dashboard instructions.
- [Linked chat tests](../../test/inbox/merged_chats_test.dart) check spacing, circle opacity, switching the active send service and both text directions. The name badge follows the send destination. Each historical message run retains its source service.

## Optional summary quality and phone delivery

In **Settings → Messages → Summary quality**, **Standard** follows the current on-device model. On devices that support local Qwen models, **Balanced** selects Qwen3.5 2B (1.3 GB) and **High** selects Qwen3.5 4B (2.7 GB). The picker shows the download size for models that are missing. These choices apply to summaries independently of suggested replies and moderation. The [model manager](../../lib/ai/qwen.dart) keeps one engine loaded at a time. Switching between two models can add latency. The examples above used 1.5B. The larger models have not been benchmarked here.

**Send summaries to phone** starts off. When enabled on a desktop, the [sync service](../../lib/ai/summary_sync.dart) sends finished automatic summaries for the map, unread list and TL;DR in encrypted batches through the Uplink account's own room. The room reaches devices signed in to that account, including phones that reconnect later. Its normal retention rules apply to encrypted packets. The app accepts summaries up to seven days old and keeps up to 160 incoming or queued results. A summary can contain private details. The payload includes a fingerprint of the input, the answer, its type, model and time. It omits the transcript and local conversation ID.

**Use desktop summaries** starts on for phones. Existing summary switches still apply. A phone can use a result with no local model if its speaker labels and message text match the desktop input. Missing history, edits, different contact names and different section boundaries can prevent a match. Unmatched chats retain local generation or excerpts. A phone with a larger selected Qwen model keeps its own work. Turning off sending stops future batches and clears pending work. Turning off receiving clears the imported cache on that phone.

The [sync tests](../../test/ai/summary_sync_test.dart) cover retries, duplicate packets, account checks, stale results and a phone without a model. The [room integration test](../../test/net/own_room_test.dart) uses a local WebSocket relay to verify that a later device receives a sealed batch without a chat notification. The [model tests](../../test/ai/qwen_download_test.dart) cover saved choices, switching back, deletion and failed downloads.
