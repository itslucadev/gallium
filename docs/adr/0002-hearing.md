# 0002: Hearing on built-in speakers and microphone

- Status: proposed. The recorded part is done; the live test has not been run.
- Date: 23 Dec 2026
- Changes: "Listening and speaking" in `docs/DECISIONS.md` and the hearing chain in `docs/plans/v0.1.md` (order, a new level gate, limits of voice ID).
- Changed by: ADR 0005 (proposed). Voice ID no longer decides what is heard, except for sound the Mac itself may have played.
- Changed by: ADR 0006. Gallium does not listen beside a dictation, only beside apps that hold the microphone all the time.
- Changed by: ADR 0009 (first texts during speech) and ADR 0010 (Gallium removes its own voice without a recording of the Mac).
- Changed by: ADR 0012 (proposed). The user can choose the recognition model.
- Changed on 24 Dec 2026: voice ID thresholds, enrollment and short commands, see "Second measurement".

## Decision

**Go for building it, with a changed design. Always-on is the default.** Lucas decided that on 24 Dec 2026, before the live test: it is the point of Gallium. Until then it was off by default. The live test now decides whether playback needs a pause, not whether Gallium listens.

The chain becomes: echo cancelling -> level gate -> voice detection -> voice ID -> recognition -> addressee check.

1. **Echo cancelling comes first**, not after voice detection. Without it, playback counts as speech almost all the time (99% of blocks for a synthetic voice). It runs only while the Mac plays sound on speakers.
2. **A level gate follows it.** The canceller lowers echo by 55 to 63 dB, but voice detection and Parakeet ignore absolute level and still picked words out of the inaudible rest. Muting blocks below -50 dBFS removed every false detection in the simulation.
3. **The loopback must never arrive later than the microphone.** 40 ms late and cancelling fails. Record both in one combined audio device and delay the microphone if needed.
4. **Voice ID uses WeSpeaker**, not CAM++, from 0.5 s of speech. It answers confirmed, unsure or rejected.
5. **Interrupting lowers playback first.** With playback louder than the user, recognition is unusable. On detected speech, duck or pause Gallium's voice at once, then recognize.

## Starting thresholds

| Setting | Value | Basis |
| --- | --- | --- |
| Voice detection on / off | 0.50 / 0.35, end after 0.75 s | no clip missed; higher values miss more and barely help with songs |
| Audio kept before speech start | 0.5 s | 256 ms blocks cut beginnings; missed tokens fall from 4.3% to 2.4% |
| Level gate after cancelling | -50 dBFS, loudest 16 ms in a 256 ms block | simulation; must be tuned to the real microphone level |
| Voice ID, 2 s or more | confirmed from cosine 0.35, rejected below 0.25, unsure in between | second measurement |
| Voice ID, 0.5 to 2 s | confirmed from 0.35, rejected below 0.15, unsure in between | second measurement |
| Voice ID, under 0.5 s | always unsure | the user scores too low to tell |
| Speech heard again after the clips | under 1.5 s, at most 450 ms more | measured with a busy Mac, 30 Dec 2026 |
| Loopback lead over microphone | 40 to 100 ms | up to 400 ms worked in simulation |
| Echo canceller | LocalVQE v1.3, 16 ms blocks | best recognition during interruptions; v1.2 is the cheaper option |

The gate and voice ID thresholds were chosen on the same data that is reported here. Expect somewhat worse numbers on new recordings.

## Measured on recorded audio

Apple M2 Pro, 16 GB, macOS 26, FluidAudio 0.18.8.

Material: 88 dictation recordings of the enrolled user on the built-in microphone (60 German over 9 days, 28 English over 3 days; only 28 English clips qualified), 160 FLEURS clips, 70 second voices (30 German from MLS, 40 English from LibriSpeech), music and street noise.

### Voice detection

- Missed speech, enrolled user: 0 of 88 clips undetected. 2.4% of recognized tokens fell outside detected speech (0.5 s kept before the start). FLEURS: 0 of 160 and 1.2%.
- There are no hand-made speech labels: Parakeet's own token times are the yardstick, so words both miss are not counted.
- False detections: none on street noise and generated quiet noise, one in 2 minutes of piano. **Songs with vocals are detected 37% to 60% of the time**, so voice detection alone cannot keep music out.

### Voice ID

Enrolled on 6 German clips, tested on the user's other 82. The second voices passed through a simulated room at 1.5 m.

| Speech used | WeSpeaker equal error rate | CAM++ equal error rate |
| --- | --- | --- |
| 1 s | 6.8% | 15.5% |
| 2 s | 2.9% | 8.1% |
| 3 s | 2.7% | 4.7% |
| 5 s | 2.8% | 4.1% |

- A threshold set on 35 voices (0.33 at 3 s) accepted none of the 310 windows from the other 35 voices.
- German enrollment carries over to English, with more rejections: 0 of 69 German and 3 of 41 English windows at that threshold.
- Those 3 windows score near zero and come from two consecutive clips that resemble each other. That fits another voice in the recording, but nobody listened to them, so they count as errors.
- The second voices are audiobook readers on other microphones. That makes them easier to reject than a relative on the same microphone.

### Recognition

| Audio | Reference | German | English |
| --- | --- | --- | --- |
| FLEURS, read sentences | human text | 5.3% (4.0 to 6.7) | 6.7% (4.6 to 8.9) |
| Enrolled user | dictation app's text | 11.8% (9.3 to 14.8) | 16.2% (5.4 to 30.6) |

Word error rate with 95% interval. The second row is **disagreement between two recognizers, not an error rate**: the dictation text is machine output, so its mistakes count against Parakeet, and mistakes both make stay hidden. The true rate for the user is unknown until the live test, where known sentences are read aloud. A language hint changed nothing.

### Echo: simulated, not measured on a real speaker

The far end (system voices rendered to files, podcast-like speech, songs, piano) went through a model of small speakers and a room, was delayed by 40 ms and mixed into the recordings. Real speakers, case vibration, system volume processing and movement are missing. This shows what the chain can do, not what it will do.

Playback only, user silent, echo from 10 dB quieter to 10 dB louder than the user:

| Chain | Own voice, share of time detected as speech | Podcast speech |
| --- | --- | --- |
| No cancelling | 99% | 88 to 90% |
| LocalVQE v1.3 | 0 / 18 / 98% (quieter / equal / louder) | 0 / 0 / 79% |
| LocalVQE v1.2 | 0 / 0 / 43% | 0 / 0 / 11% |
| Either one plus level gate | 0% | 0% |

Voice ID is a second barrier: no playback window scored above 0.14, against a threshold of 0.40.

The user speaking during playback (24 clips, 323 words; compared with Parakeet on the same clip without echo):

| Echo against the user | Word errors, no cancelling | Word errors, v1.3 plus gate | User's 3 s windows below 0.33 |
| --- | --- | --- | --- |
| none | 0% (reference) | 4% | 0 of 28 |
| 10 dB quieter | 55% | 8% | 0 of 28 |
| equal | 110% | 20% | 2 of 27 |
| 10 dB louder | 122% | 61% | 6 of 23 |

Clock drift of 200 ppm did no visible harm in these short clips; long sessions are untested.

### Speed and load

Other builds were running on the Mac, so times are upper-end values.

| Step | Median time | Real-time factor |
| --- | --- | --- |
| Voice detection, 30 s | 28 ms | 0.001 |
| Parakeet, 3 s / 14 s | 60 / 92 ms | 0.020 / 0.007 |
| WeSpeaker, 3 s | 24 ms | 0.008 |
| LocalVQE v1.3 / v1.2, per 16 ms | 2.2 / 1.3 ms (99th percentile 8.7 / 4.1) | 0.14 / 0.08 |

| State, fed at real-time pace from files for 15 s | Processor (one core = 100%) | Memory |
| --- | --- | --- |
| Idle, voice detection only | 0.3% | about 300 MB |
| Idle with playback, cancelling on (v1.2 / v1.3) | 10% / 16% | about 300 MB |
| Listening: v1.3, partial text every second, voice ID | 25% | about 300 MB |

Memory is the process footprint with all models loaded, including the two not chosen. Neural Engine use, energy and the cost of audio capture are not included.

## Model licenses

Checked on 23 Dec 2026 at the publishers' own pages.

| Model | License | Fits GPL-3.0 distribution |
| --- | --- | --- |
| Silero VAD | MIT | yes |
| Parakeet TDT 0.6B v3 (NVIDIA) and its Core ML version | CC-BY-4.0 | yes, with attribution |
| WeSpeaker ResNet34-LM, `wespeaker_v2` | CC-BY-4.0 (WeSpeaker, pyannote; confirmed in the converter's notice) | yes, with attribution to WeSpeaker, pyannote and Fluid Inference and a note that it was converted |
| pyannote segmentation 3.0 (loaded together with WeSpeaker) | MIT | yes |
| LocalVQE v1.2 and v1.3 | Apache-2.0 | yes |
| CAM++ | **conflicting**: Apache-2.0 on the original model page, but the Core ML version points to FunASR, whose model license adds conduct rules and automatic termination | treat as no; WeSpeaker replaces it |
| FluidAudio | Apache-2.0 | yes; build with only the `Diarizer` trait, which leaves out the prebuilt text-normalization binary |

The GNU project lists CC-BY-4.0 as compatible with all GPL versions. WeSpeaker was trained on VoxCeleb, whose recordings belong to their original owners; the publisher licenses the weights as CC-BY-4.0, and this ADR relies on that. This is a reading of the licenses, not legal advice.

## Second measurement

24 Dec 2026, offline: about 290 dictations of the user and 70 other voices (audiobook readers, easier to reject than a relative). The first measurement set the bar for confirming too high: a noisy room pushed the user below it, and speech under 2 s was never confirmed.

### Voice ID

Enrolled with three German and three English clips. Before and after, in %:

| Speech | User, German: confirmed | User, English: confirmed | User with noise (5 dB): confirmed | Others: confirmed | Others: not rejected |
| --- | --- | --- | --- | --- | --- |
| 1 s | 0 -> 85 | 0 -> 68 | 0 -> 24 | 0 -> 0.1 | 9.9 -> 9.9 |
| 1.5 s | 0 -> 96 | 0 -> 86 | 0 -> 45 | 0 -> 0.2 | 12.2 -> 12.2 |
| 2 s | 98 -> 98 | 88 -> 88 | 57 -> 57 | 0.2 -> 0.2 | 0.2 -> 2.4 |
| 3 s | 99 -> 99.5 | 89 -> 91 | 56 -> 76 | 0.0 -> 0.2 | 0.0 -> 3.4 |

At 1 s one other voice was confirmed 3.7% of the time and 66 of 70 never. English rests on few clips. What this means for trust is in ADR 0005.

### Enrollment

Always three sentences in German and three in English, the language of the interface first. One mean print per microphone: a print per language let in more others for the same result. Whoever speaks only one language can skip the other half and keeps a print of at least three sentences. Measured on the user, confirmed in %:

| Enrolled with 4 s of each | German 1 s / 2 s | English 1 s / 2 s |
| --- | --- | --- |
| 3 German + 3 English | 79 / 98 | 59 / 94 |
| 3 German only | 74 / 97 | 49 / 86 |
| 3 English only | 69 / 97 | 57 / 95 |

So skipping costs up to 5 points in the language that was read, and about 10 in the one that was not. The length of a sentence between 3 and 5 s made no difference. Clips that resembled no other clip were left out, so these numbers are optimistic.

A voiceprint stores the version of the sentences. Prints without one are version 1: they still work, and `outdatedMicrophones` names them.

### Short commands

Alone, Parakeet often takes a short German command for another language. Speech under 1.5 s is therefore recognized three times: alone, after a German clip and after an English one, whose words are taken out again. The text it is surest of wins, with two rules against made-up words: the plain text wins at equal confidence, and nothing understood plainly stays nothing.

| Material | Words different | Exactly right |
| --- | --- | --- |
| System voices, 73 German commands | 77% -> 35% | 23% -> 63% |
| System voices, 45 English commands | 8% -> 10% | 89% -> 89% |
| The user, 21 German clips, against the dictation app | 28% -> 21% | 57% -> 57% |

English gets slightly worse (2 commands better, 4 worse). No word of a clip ended up in any of the 176 texts. Of 110 noises and pieces of music none got words that had none before. One piece of a song got more words than without the clips.

It takes 120 ms more in the median and at most 130 ms on a quiet M2 Pro. With other builds running it was 196 and 332 ms. At first the clips were left out when they would take more than 150 ms together. That was wrong: a busy Mac lost them for most commands. Since 30 Dec 2026 they may take 450 ms. The pause is noticed after 150 ms and speech ends after 750 ms of quiet, so the final text comes no later. Only what counts at the pause itself, like "stop", comes later on a busy Mac, by at most those 450 ms.

| 48 short German commands, system voices | At most 150 ms | At most 450 ms |
| --- | --- | --- |
| Quiet Mac | 95%, 156 / 167 ms | 95%, 143 / 156 ms |
| 20 busy processes | 66 to 68%, 155 / 182 ms | 95%, 242 / 267 ms |
| 40 busy processes | 64%, 133 / 244 ms | 87 to 93%, 367 / 639 ms |

Exactly right, and median / p90 from the pause to the text, the same recordings everywhere. So it costs nothing on a quiet Mac and about 90 ms on a busy one. If even 450 ms are not enough, the clips are still left out, and the system log says so (`HearingLog.clipsLeftOut`).

**The clips are made on the user's Mac**, by its system voices after every start, silently and in memory only. The license of macOS (section 2 F) allows the voices only on the Mac itself and forbids redistributing recordings of them, so none are shipped. Without a German and an English voice there are no clips and the plain text counts.

## Open until the live test

- Real echo on built-in speakers at normal volume, and whether -50 dBFS suits the real microphone.
- Timing between loopback and microphone in the combined device.
- Being quiet while another app dictates, and listening again right after it (ADR 0006).
- A real second person in the room, distance, and keyboard noise.
- True word error rate for the user, and processor load with live capture.

**Always-on stays as it is** if, on live audio after cancelling and gate:

- Gallium's voice, podcast and song: no window passes voice ID, and at most one detection per 25 s step.
- Second person: at most 1 window in 10 accepted.
- Enrolled user: at least 9 in 10 windows accepted.
- Word error rate at most 10% without playback and 25% while Gallium speaks.

If only the playback cases fail, always-on pauses while the Mac plays sound on speakers and works fully on headphones. If the enrolled voice fails too, push-to-talk becomes the default for v0.1.
