"""How well the feelings model suggests, the way the app does it
(lib/diary/ai/feelings.dart): nearest example line per word, gated against
the plain lines.

    .venv/bin/python tool/ai/evaluate.py out/feelings-e5-small-int8.tflite

eval/set-a.json and set-b.json are diary sentences with the words that fit;
eval/plain-entries.json are entries with no feeling to suggest. The shipped
model (models-feelings-1): set A right first 31 of 38 suggested, set B 15
of 25; 2 of 15 plain entries get a word.
"""
import json, os, sys

import numpy as np
from ai_edge_litert.interpreter import Interpreter
from huggingface_hub import hf_hub_download
from tokenizers import Tokenizer

from examples import feelings, plain

here = os.path.dirname(__file__)
tok = Tokenizer.from_file(hf_hub_download('intfloat/e5-small-v2', 'tokenizer.json', revision='ffb93f3bd4047442299a41ebb6fa998a38507c52'))
it = Interpreter(model_path=sys.argv[1])
run = {k: it.get_signature_runner(k) for k in ['s32', 's128']}


def emb(t):
    ids = tok.encode('query: ' + t).ids
    n = 32 if len(ids) <= 32 else 128
    if len(ids) > n:
        ids = ids[:3] + ids[len(ids) - (n - 4):-1] + ids[-1:]  # [CLS] query : ... the end [SEP]
    a = np.zeros((1, n), np.int64)
    m = np.zeros((1, n), np.int64)
    a[0, :len(ids)] = ids
    m[0, :len(ids)] = 1
    return list(run['s%d' % n](args_0=a, args_1=m).values())[0][0]


words = list(feelings)
A = {w: np.stack([emb(x) for x in feelings[w]]) for w in words}
P = np.stack([emb(x) for x in plain])


def suggest(t):
    v = emb(t)
    sc = {w: float((A[w] @ v).max()) for w in words}
    r = sorted(words, key=lambda w: -sc[w])
    if sc[r[0]] - float((P @ v).max()) <= 0:
        return []
    return r[:2] if sc[r[0]] - sc[r[1]] <= 0.02 else r[:1]


for name in ['set-a', 'set-b']:
    cases = json.load(open(os.path.join(here, 'eval', name + '.json')))
    got = [suggest(t) for t, _ in cases]
    top1 = sum(bool(g) and g[0] in ok for g, (_, ok) in zip(got, cases))
    print(f'{name}: top-1 {top1} of {sum(bool(g) for g in got)} suggested ({len(cases)} sentences)')
neutral = json.load(open(os.path.join(here, 'eval', 'plain-entries.json')))
print(f'plain entries given a feeling: {sum(bool(suggest(t)) for t in neutral)} of {len(neutral)}')
