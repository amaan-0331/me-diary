"""The feeling words' example lines and the plain lines, read from
lib/diary/ai/feeling_examples.dart so the tools score what the app ships."""
import os, re

_src = open(os.path.join(os.path.dirname(__file__), '../../lib/diary/ai/feeling_examples.dart')).read()
_str = r"'((?:[^'\\]|\\.)*)'"


def _strings(s):
    return [m.encode().decode('unicode_escape') if '\\u' in m else m.replace("\\'", "'") for m in re.findall(_str, s)]


feelings = {}
for m in re.finditer(r"^\s*" + _str + r":\s*\[(.*?)\],", _src.split('const plainExamples')[0], re.M):
    feelings[m.group(1)] = _strings(m.group(2))
plain = _strings(_src.split('const plainExamples')[1])
