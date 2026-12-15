"""Writes lib/diary/ai/unicode_tables.dart from Python's Unicode database.

    python3 tool/ai/unicode_tables.py lib/diary/ai/unicode_tables.dart
"""
import unicodedata as u, sys
def ranges(pred):
    out=[]; start=None
    for c in range(0x110000):
        if pred(c):
            if start is None: start=c
        elif start is not None: out.append((start,c-1)); start=None
    if start is not None: out.append((start,0x10FFFF))
    return out
cat=lambda c:u.category(chr(c))
punct=ranges(lambda c: cat(c).startswith('P') or (33<=c<=47 or 58<=c<=64 or 91<=c<=96 or 123<=c<=126))
mn=ranges(lambda c: cat(c)=='Mn')
ctrl=ranges(lambda c: cat(c) in ('Cc','Cf') and chr(c) not in '\t\n\r')
zs=ranges(lambda c: cat(c)=='Zs')
dec={}
for c in range(0x110000):
    if 0xAC00<=c<=0xD7A3: continue
    ch=chr(c); n=u.normalize('NFD',ch)
    if n==ch: continue
    s=''.join(x for x in n if u.category(x)!='Mn')
    if s!=ch: dec[c]=s
print('unicode',u.unidata_version,'punct',len(punct),'mn',len(mn),'ctrl',len(ctrl),'zs',len(zs),'dec',len(dec), file=sys.stderr)
def lst(name, rs): return f"const {name} = <int>[{', '.join(f'0x{a:X}, 0x{b:X}' for a,b in rs)}];\n"
keys=sorted(dec)
# decompositions as parallel lists: codepoints and their replacement strings joined by \u0000
out=f"""// Generated from Python's Unicode {u.unidata_version} database by the script in
// tool/ai/unicode_tables.py: what the e5 tokenizer (BertNormalizer, BertPreTokenizer)
// needs to know about characters. Don't edit by hand.

// ignore_for_file: lines_longer_than_80_chars

/// Punctuation (Unicode P*, and ASCII symbols), as inclusive start, end pairs.
{lst('punctuationRanges', punct)}
/// Non-spacing marks (Mn): accents, dropped after decomposing.
{lst('markRanges', mn)}
/// Control and format characters (Cc, Cf) other than tab and newlines: dropped.
{lst('controlRanges', ctrl)}
/// Space separators (Zs): read as a space.
{lst('spaceRanges', zs)}
/// Characters whose canonical decomposition, without its marks, is something else:
/// "é" is "e". Hangul syllables are worked out instead.
const decomposedFrom = <int>[{', '.join(f'0x{k:X}' for k in keys)}];
const decomposedTo = <String>[{', '.join(repr(dec[k]).replace('\\\\','\\\\\\\\') if False else 'r'+repr(dec[k]) if "'" not in dec[k] else '"'+dec[k]+'"' for k in keys)}];
"""
open(sys.argv[1],'w').write(out)
