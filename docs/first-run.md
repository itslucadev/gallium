# First run

From a checkout to the first spoken request. Needs an Apple silicon Mac with macOS 26, Xcode 27 and XcodeGen (`brew install xcodegen`).

## 1. Build

Sign with your own certificate once (`Config/Signing.example.xcconfig` says how). Otherwise macOS forgets every permission on each rebuild.

```sh
xcodegen generate
xcodebuild build -project Gallium.xcodeproj -scheme Gallium -destination 'platform=macOS,arch=arm64' -derivedDataPath build
open build/Build/Products/Debug/Gallium.app
```

Gallium has no Dock icon: it is the orb at the top of the screen and the circle in the menu bar. Move the pointer over the orb, for the microphone and voice switches; click it to type.

## 2. Set up

The window leads through everything; what is skipped can be done later in the settings. After every step it goes on where it stopped, also after a restart.

| Step | What to do |
| --- | --- |
| Accessibility, Screen Recording | Click the row and drag Gallium from the panel into the list in System Settings. After Screen Recording use the restart link in the row. |
| Microphone | Agree to the question of macOS. The speech models (about 510 MB) then download; the pill shows the progress. |
| System audio | Click the row and agree. Only always-on listening needs it. |
| Main model | Claude Code or Codex if installed and signed in, otherwise a key for OpenRouter or your own address. |
| Keys (optional) | OpenRouter for the fast decision model, ElevenLabs for the voice. Both are checked without a charge and kept in the Keychain. |
| Local model (optional) | Later, in Settings > Model > Local model: 1.1 GB, needs the OpenRouter key. Clicks into fields and types without the main model. |
| Voice (optional) | Choose a voice, read five sentences aloud. |

## 3. Try it

Just speak, or click the orb and type, in this order. With the microphone switched off, hold Control-Option-Space while speaking:

1. "What can you see on my screen?" - an answer, nothing is clicked.
2. "Open Safari" - done at once, without the main model and without a word. "Close Safari" closes it without a question.
3. "Write a note called Gallium test with the word hello" - Gallium works in Notes. You can use the mouse meanwhile. Only if you move it while Gallium types or scrolls for more than a second, it pauses, and a card says how to go on. Click "Continue". With the microphone switched off you can also hold the talk key and say "continue".
4. "Delete this note" - Gallium asks first. Without a click on yes nothing happens, and a typed yes does not count. While it asks, you can also hold the talk key and say yes.
5. "Let's make a plan: open Notes, write a note with the word hello, open Mail, quit Safari. Then do it." - a checklist appears, and Gallium ticks off one item after the other.
6. Any longer task, then Esc twice: everything stops.
7. "Open Safari and look for the weather in Hamburg" in one breath - Safari opens while you still speak.
8. "Tell me something about copper", and talk over the answer: Gallium falls silent at your first sound and follows your new sentence. After a cough it goes on. "Stop" also ends the task, "be quiet" only the talking.

Settings > General > Asking first, also in the menu bar, decides when Gallium asks: "Always ask", "Ask when unclear" (only if you did not clearly order the step) or "Never ask".

Gallium always listens, unless the microphone switch is off. Then it hears you only while you hold the talk key, and the microphone is released again afterwards. Settings > Listening limits it to the talk key for good. While Gallium listens by itself, Control-Option-Space belongs to other apps, except while Gallium asks you something or you dictate into another app.

While you dictate into another app, Gallium is quiet and the orb is gray. What you say counts only while you hold the talk key. Afterwards Gallium listens again by itself.

How long each step takes, without any content:

```sh
/usr/bin/log stream --predicate 'subsystem == "app.getgallium.Gallium" AND category IN {"latency", "hearing"}'
```

The category "hearing" says why speech was dropped or held back. Afterwards `/usr/bin/log show --last 10m` with the same predicate shows it too. How to measure without a microphone: `docs/speed.md`.

The same steps are signposts in Instruments (os_signpost, category "latency").

## 4. Tests

These run at any time. They open nothing and need no key or permission:

```sh
scripts/check
xcodebuild test -project Gallium.xcodeproj -scheme GalliumTests -destination 'platform=macOS,arch=arm64' -derivedDataPath build
```

The UI tests drive the real app, move the pointer and type. Quit Gallium, do step 2 up to Screen Recording, save your work, and leave the Mac alone while they run. macOS asks once whether Xcode may control the Mac.

```sh
run=test-results/$(date +%F)-app
mkdir -p $run
xcodebuild test -project Gallium.xcodeproj -scheme Gallium -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build -resultBundlePath $run/run.xcresult -only-testing:GalliumUITests/AppRequestTests
```

Start with `AppRequestTests` as above. Without `-only-testing` all of them run; the `PilotNotesTests` leave notes in Notes. A result bundle is never overwritten, so use a new folder for each run.

In a test run (debug builds only) Gallium keeps its settings in a file of its own, never reads the Keychain, and has a silent voice, no microphone and a prepared main model:

| Argument | Effect |
| --- | --- |
| `-skipOnboarding YES` | no onboarding window |
| `-scriptedModel <path>` | the steps in this JSON file replace the main model |
| `-realModel YES` | your own Claude Code answers; the only way to the network |

`-AppleLanguages` alone starts a test run as well. So to try another language with your own settings, change it in System Settings.

## 5. Start over

Switch off Settings > General > Open at login and quit Gallium first. This deletes settings, keys, voiceprints, downloaded models and permissions:

```sh
defaults delete app.getgallium.Gallium
defaults delete app.getgallium.Gallium.tests
for name in openRouter customAPI elevenLabs; do
  security delete-generic-password -s app.getgallium.Gallium -a $name
done
security delete-generic-password -s app.getgallium.Gallium.voice
rm -r ~/Library/Application\ Support/Gallium
tccutil reset All app.getgallium.Gallium
```

"Not found" only means that there was nothing to delete.
