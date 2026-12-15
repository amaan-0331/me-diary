"""The feelings model: e5-small-v2 as a LiteRT model with 8-bit weights.

    python3.12 -m venv .venv && .venv/bin/pip install -r tool/ai/requirements.txt
    .venv/bin/python tool/ai/convert.py out/

Writes out/feelings-e5-small-int8.tflite and out/e5-small-vocab.txt, the two
files of the "models-feelings-<n>" GitHub release (lib/diary/ai/ai.dart lists
them with their sizes and SHA-256).

The model takes token ids and their mask (int64 [1, n]: "args_0", "args_1")
and gives a normalised mean-pooled embedding (float [1, 384]: "output_0").
Two signatures, "s32" and "s128", for short and long texts (Ai.kt).
"""
import os, sys

import torch
import litert_torch
from ai_edge_quantizer import quantizer, recipe
from tokenizers import Tokenizer
from transformers import AutoModel

MODEL = 'intfloat/e5-small-v2'
REVISION = 'ffb93f3bd4047442299a41ebb6fa998a38507c52'
out = sys.argv[1]
os.makedirs(out, exist_ok=True)


class Embed(torch.nn.Module):
    def __init__(self, bert):
        super().__init__()
        self.bert = bert

    def forward(self, input_ids, attention_mask):
        h = self.bert(input_ids=input_ids, attention_mask=attention_mask, token_type_ids=torch.zeros_like(input_ids)).last_hidden_state
        m = attention_mask.unsqueeze(-1).to(h.dtype)
        v = (h * m).sum(1) / m.sum(1).clamp(min=1e-9)
        return torch.nn.functional.normalize(v, dim=-1)


def args(n):
    return (torch.zeros((1, n), dtype=torch.int64), torch.ones((1, n), dtype=torch.int64))


e = Embed(AutoModel.from_pretrained(MODEL, revision=REVISION).eval()).eval()
f32 = os.path.join(out, 'e5-small-f32.tflite')
litert_torch.signature('s32', e, args(32)).signature('s128', e, args(128)).convert().export(f32)

q = quantizer.Quantizer(f32)
q.load_quantization_recipe(recipe.dynamic_wi8_afp32())
q.quantize().export_model(os.path.join(out, 'feelings-e5-small-int8.tflite'), overwrite=True)
os.remove(f32)

# The vocabulary, one token a line in id order, for lib/diary/ai/wordpiece.dart.
from huggingface_hub import hf_hub_download
tok = Tokenizer.from_file(hf_hub_download(MODEL, 'tokenizer.json', revision=REVISION))
vocab = tok.get_vocab()
with open(os.path.join(out, 'e5-small-vocab.txt'), 'w') as f:
    f.write(''.join(t + '\n' for t, _ in sorted(vocab.items(), key=lambda kv: kv[1])))
print('done:', out)
