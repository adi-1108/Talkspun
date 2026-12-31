"""Lower the BloodUI Button style subset used by the native SwiftUI host."""
import re
from pathlib import Path

base = Path(__file__).parent
styles = (base/'styles.blood').read_text()
button = (base/'button.blood').read_text()
def number(pattern, src=styles):
    return re.search(pattern + r'(\d+(?:\.\d+)?)', src)[1]
lines = ['// Generated from Vendor/BloodUI by native.py. MIT, Denish Navadiya.',
         'import SwiftUI', 'enum BloodTokens {']
for size in ['Sm','Md','Lg']:
    block = styles.split('ButtonSize.'+size+' => Metrics {')[1].split('}')[0]
    props = [number(k + ': ', block) for k in ('h','icon_pt','icon_gap')]
    lines.append('    static let '+size.lower()+': (height: CGFloat, icon: CGFloat, gap: CGFloat) = ('+', '.join(props)+')')
for key,pat in [('pressed',r'pressed_opacity: .Some\('),('disabled','    opacity: '),('scale','PRESS_SCALE: f32 = ')]:
    lines.append('    static let '+key+' = '+number(pat))
for role in ['Default','Secondary','Ghost','Outline']:
    block = styles.split('ButtonVariant.'+role+' => ButtonPalette {')[1].split('}')[0]
    fields = [re.search(k+r': (?:theme\.|ui\.Color\.)(\w+)',block)[1] for k in ['bg','fg']]
    assert 'ButtonVariant' in button
    lines.append('    static let '+role.lower()+'Role: (bg: Ink, fg: Ink, border: CGFloat) = (.'+fields[0]+', .'+fields[1]+', '+number('border_w: ',block)+')')
lines.extend(['    enum Ink { case primary, primary_foreground, secondary, secondary_foreground, clear, foreground }','}'])
out = base.parents[1]/'Sources/TalkspunUI/BloodTokens.swift'
text = '\n'.join(lines)+'\n'
if not out.exists() or out.read_text()!=text:
    out.write_text(text)
