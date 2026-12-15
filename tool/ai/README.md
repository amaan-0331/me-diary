# The feelings model

Feeling suggestions (lib/diary/ai/) run [e5-small-v2](https://huggingface.co/intfloat/e5-small-v2)
(MIT, third_party/e5-small-v2/) on the phone with LiteRT. It turns text into a vector. An entry is
compared with a few example lines for each feeling word (lib/diary/ai/feeling_examples.dart) and
with plain, feeling-free lines. It gets the nearest word, unless it reads plainer than that.

The model isn't in the APK. The app downloads it once you turn AI on, from the
`models-feelings-1` GitHub release, a prerelease the app's updater ignores (it reads `v*` tags).

| File | What |
| --- | --- |
| convert.py | Builds the model (8-bit weights, 36 MB) and its vocabulary |
| evaluate.py | Scores it on eval/ the way the app suggests |
| golden.py | The tokenizer's expected ids, for test/diary/ai/wordpiece_test.dart |
| unicode_tables.py | lib/diary/ai/unicode_tables.dart, for the Dart tokenizer |
| examples.py | Reads the example lines from the Dart file |

Needs Python 3.12: `python3.12 -m venv .venv && .venv/bin/pip install -r tool/ai/requirements.txt`.

A new model or vocabulary goes out as a new release (`models-feelings-2`) with its sizes
and SHA-256 in lib/diary/ai/ai.dart, and a new folder name (`feelings-2`) so phones fetch it.
