"""The tokenizer's expected ids (test/fixtures/ai/tokenizer-golden.json) from
Hugging Face's own tokenizer, for test/diary/ai/wordpiece_test.dart.

    .venv/bin/python tool/ai/golden.py test/fixtures/ai/tokenizer-golden.json
"""
import json, os, sys

from huggingface_hub import hf_hub_download
from tokenizers import Tokenizer

from examples import feelings, plain

tok = Tokenizer.from_file(hf_hub_download('intfloat/e5-small-v2', 'tokenizer.json', revision='ffb93f3bd4047442299a41ebb6fa998a38507c52'))
here = os.path.dirname(__file__)
tricky = ["Couldn't sleep, kept replaying the meeting in my head.", 'Café crème — naïve résumé!', 'I’m so tired… 😴😴',
          "Ammi's biryani 🍛 was 10/10!!!", 'امی کی یاد آ رہی ہے', 'Mera dil udaas hai aaj', '日本へ行きたい', 'e-mail me @ 3:45pm, ok?',
          '   lots   of\tspaces\n\nand lines  ', 'Supercalifragilisticexpialidocious antidisestablishmentarianism', 'ÅNGSTRÖM ÇA VA',
          "don't won't can't shouldn't’ve", '', 'a' * 120 + ' end', 'Ⅻ ①②③ ﬁx ½', '한국어 텍스트']
texts = tricky + ['query: ' + t for ws in feelings.values() for t in ws] + ['query: ' + t for t in plain]
for name in ['set-a', 'set-b']:
    texts += ['query: ' + t for t, _ in json.load(open(os.path.join(here, 'eval', name + '.json')))]
json.dump([{'text': t, 'ids': tok.encode(t).ids} for t in texts], open(sys.argv[1], 'w'), ensure_ascii=False)
print(len(texts), 'cases')
