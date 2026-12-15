import sys
sys.stdout.reconfigure(encoding='utf-8')
from diff_stack import get_stack

s1 = get_stack(r'F:\SteamLibrary\steamapps\common\RESIDENT EVIL requiem BIOHAZARD requiem\reframework\autorun\DualWield.lua.bak_pre_recap')
s2 = get_stack(r'F:\SteamLibrary\steamapps\common\RESIDENT EVIL requiem BIOHAZARD requiem\reframework\autorun\DualWield.lua')

print('s1 unclosed lines:')
for x in s1:
    print(' ', x[0], x[1], repr(x[2]))

print('s2 unclosed lines:')
for x in s2:
    print(' ', x[0], x[1], repr(x[2]))
