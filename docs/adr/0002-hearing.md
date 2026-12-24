# 0002: Hearing on built-in speakers and microphone

- Status: proposed. The recorded part is done; the live test has not been run.
- Date: 23 Dec 2026
- Changes: "Listening and speaking" in `docs/DECISIONS.md` and the hearing chain in `docs/plans/v0.1.md` (order, a new level gate, limits of voice ID).
- Changed by: ADR 0005 (proposed). Voice ID no longer decides what is heard, except for sound the Mac itself may have played.

## Decision

**Go for building it, with a changed design. Always-on is the default.** Lucas decided that on 24 Dec 2026, before the live test: it is the point of Gallium. Until then it was off by default. The live test now decides whether playback needs a pause, not whether Gallium listens.

The chain becomes: echo cancelling -> level gate -> voice detection -> voice ID -> recognition -> addressee check.

1. **Echo cancelling comes first**, not after voice detection. Without it, playback counts as speech almost all the time (99% of blocks for a synthetic voice). It runs only while the Mac plays sound on speakers.
2. **A level gate follows it.** The canceller lowers echo by 55 to 63 dB, but voice detection and Parakeet ignore absolute level and still picked words out of the inaudible rest. Muting blocks below -50 dBFS removed every false detection in the simulation.
3. **The loopback must never arrive later than the microphone.** 40 ms late and cancelling fails. Record both in one combined audio device and delay the microphone if needed.
4. **Voice ID uses WeSpeaker**, not CAM++, and is only trusted from about 2 s of speech. Short commands need another signal (see "Short commands").
5. **Interrupting lowers playback first.** With playback louder than the user, recognition is unusable. On detected speech, duck or pause Gallium's voice at once, then recognize.

## Starting thresholds

| Setting | Value | Basis |
| --- | --- | --- |
| Voice detection on / off | 0.50 / 0.35, end after 0.75 s | no clip missed; higher values miss more and barely help with songs |
| Audio kept before speech start | 0.5 s | 256 ms blocks cut beginnings; missed tokens fall from 4.3% to 2.4% |
| Level gate after cancelling | -50 dBFS, loudest 16 ms in a 256 ms block | simulation; must be tuned to the real microphone level |
| Voice ID, 3 s or more | cosine 0.40 | rejects user 4.5%, accepts others 0.2% |
| Voice ID, 2 to 3 s | cosine 0.35 | rejects user 6.6%, accepts others 0.3% |
| Voice ID, under 2 s | not decisive | at 1 s and 0.25: rejects user 11%, accepts others 1.3% |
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

## Short commands

"Open Safari" lasts about a second, where voice ID is weakest. Proposal for S7, not tested:

- Under 2 s, treat voice ID as a hint: reject below 0.15, otherwise leave it to the addressee check.
- Accept short follow-ups while a conversation with a verified voice is running.
- Actions behind the safety gate always need a verified voice or a click.

## Open until the live test

- Real echo on built-in speakers at normal volume, and whether -50 dBFS suits the real microphone.
- Timing between loopback and microphone in the combined device.
- Listening while a dictation app holds the microphone.
- A real second person in the room, distance, and keyboard noise.
- True word error rate for the user, and processor load with live capture.

**Always-on stays as it is** if, on live audio after cancelling and gate:

- Gallium's voice, podcast and song: no window passes voice ID, and at most one detection per 25 s step.
- Second person: at most 1 window in 10 accepted.
- Enrolled user: at least 9 in 10 windows accepted, also beside the dictation app.
- Word error rate at most 10% without playback and 25% while Gallium speaks.

If only the playback cases fail, always-on pauses while the Mac plays sound on speakers and works fully on headphones. If the enrolled voice fails too, push-to-talk becomes the default for v0.1.
