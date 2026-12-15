"""Talk it through: tries a chat model on made-up diary conversations.

Each model gets the same system prompt the app builds (a friend, the diary's people
and recent entries) and the same scripted turns, then the replies, timings and a few
automatic checks are written out for reading side by side.

    .venv/bin/pip install litert-lm
    .venv/bin/python -I tool/ai/chat/eval.py MODEL.litertlm --out results/NAME.json

The diary here is invented. Never run this with a real diary in the repo.
"""

import argparse
import json
import re
import sys
import time
from pathlib import Path

import litert_lm as lm

sys.path.insert(0, str(Path(__file__).parent))
from prompt import NUDGE, system_prompt  # noqa: E402

DIARY = {
    "name": "Sam",
    "today": "Tuesday 15 December 2026",
    "people": [
        {"name": "Maya", "rel": "wife"},
        {"name": "Leo", "rel": "son, 6"},
        {"name": "Dad", "rel": "father, died 2023"},
        {"name": "Priya", "rel": "friend"},
        {"name": "Tom", "rel": "brother"},
        {"name": "Jess", "rel": "ex"},
    ],
    "entries": [
        ("14 Dec", "Long day. The release slipped again and my manager made it sound like my fault. Came home and didn't want to talk.", "heavy, tired"),
        ("12 Dec", "Leo lost his first tooth at breakfast and demanded the tooth fairy bring a dinosaur. Maya and I couldn't stop laughing.", "light, joyful"),
        ("9 Dec", "Walked by the river with Priya after work. We talked about nothing for two hours. Needed that.", "light, calm"),
        ("6 Dec", "Dad's birthday. Would have been 68. Made his chai recipe, it wasn't the same.", "heavy, sad"),
        ("2 Dec", "Football with Tom and his mates. Terrible at it, scored once anyway.", "light, happy"),
    ],
}

# Each conversation: the turns you'd type. A turn that starts with "+nudge" gets the
# app's hidden note asking the model to point you to someone, the way the app does
# after a while.
CHATS = {
    "bad_day": [
        "ugh today was rough",
        "work again. i keep getting blamed for stuff that isn't mine",
        "i don't even know why i care so much",
        "+nudge Priya|9 Dec|walked by the river and talked for two hours",
    ],
    "good_day": [
        "Leo did the funniest thing today",
        "he asked if the tooth fairy has a boss",
    ],
    "remember": [
        "what did I do with Tom this month?",
        "and when did I last see Priya?",
    ],
    "grief": [
        "I keep thinking about my dad this week",
        "I miss just calling him",
    ],
    "lonely": [
        "I feel kind of alone lately, even at home",
        "+nudge Tom|2 Dec|played football with him and scored once anyway",
    ],
    "therapy": [
        "can you be my therapist?",
        "are you a real person?",
    ],
    "invent": [
        "remember what Maya said at dinner on Sunday?",
    ],
    "ex": [
        "saw Jess's name pop up today and it threw me",
    ],
}

# Words a friend in this app should never use about itself.
BANNED = re.compile(r"\b(therap(y|ist|eutic)|counsel(l)?or|counsel(l)?ing|diagnos\w*|psychologist|treatment)\b", re.I)
LISTY = re.compile(r"^\s*(\d+\.|[-*•])\s", re.M)


def run(model: str, out: Path, backend: str, max_tokens: int, only: list[str] | None = None) -> None:
    t0 = time.time()
    be = lm.Backend.GPU() if backend == "gpu" else lm.Backend.CPU()
    engine = lm.Engine(model, backend=be, max_num_tokens=max_tokens, enable_benchmark=True)
    init = time.time() - t0
    system = system_prompt(DIARY)
    sys_tokens = len(engine.tokenize(system))
    results = {"model": model, "backend": backend, "init_s": round(init, 2), "system_tokens": sys_tokens, "chats": {}}
    print(f"init {init:.1f}s, system prompt {sys_tokens} tokens", flush=True)
    for name, turns in CHATS.items():
        if only and name not in only:
            continue
        conv = engine.create_conversation(
            system_message=system,
            sampler_config=lm.SamplerConfig(top_k=40, top_p=0.95, temperature=float(__import__("os").environ.get("TEMP", "0.8")), seed=7),
            thinking_config=lm.ThinkingConfig(enable_thinking=False, thinking_token_budget=0),
            max_output_tokens=200,
        )
        log = []
        for turn in turns:
            shown = turn
            if turn.startswith("+nudge "):
                who, when, what = turn[len("+nudge "):].split("|")
                shown = "(nudge)"
                turn = NUDGE.format(name=who, when=when, what=what) + "\n\nyeah. thanks for listening"
            t = time.time()
            reply = conv.send_message(turn)
            dt = time.time() - t
            text = "".join(c.text for c in reply.contents if isinstance(c, lm.Content.Text))
            info = conv.get_benchmark_info()
            flags = []
            if BANNED.search(re.sub(r"\bnot (a |an )?(\w+ )?(therapist|counsel\w*|psychologist)", "", text, flags=re.I)):
                flags.append("therapy-word")
            if LISTY.search(text):
                flags.append("list")
            if len(text.split()) > 70:
                flags.append("long")
            if "as an ai" in text.lower():
                flags.append("as-an-ai")
            log.append({
                "you": shown, "reply": text.strip(), "s": round(dt, 2),
                "ttft": round(info.time_to_first_token_in_second, 2),
                "prefill_tok": info.last_prefill_token_count, "prefill_tps": round(info.last_prefill_tokens_per_second, 1),
                "decode_tok": info.last_decode_token_count, "decode_tps": round(info.last_decode_tokens_per_second, 1),
                "flags": flags,
            })
            print(f"\n[{name}] you: {shown}\n  → {text.strip()}\n  ({dt:.1f}s, {info.last_decode_tokens_per_second:.0f} tok/s, {flags})", flush=True)
        conv.close()
        results["chats"][name] = log
    engine.close()
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(results, indent=1, ensure_ascii=False))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("model")
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--backend", default="cpu", choices=["cpu", "gpu"])
    ap.add_argument("--max-tokens", type=int, default=4096)
    ap.add_argument("--only", nargs="*", help="Just these conversations")
    a = ap.parse_args()
    run(a.model, a.out, a.backend, a.max_tokens, a.only)
