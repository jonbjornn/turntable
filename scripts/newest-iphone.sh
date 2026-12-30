#!/bin/bash
# Prints the ID of a simulator: the newest iPhone Pro on the newest iOS that this Xcode has.
set -euo pipefail
xcrun simctl list devices available -j | python3 -c "
import json, re, sys
found = [([int(n) for n in re.findall(r'\d+', runtime.split('iOS-')[1])], int(re.search(r'\d+', d['name'])[0]), d['udid'])
         for runtime, devices in json.load(sys.stdin)['devices'].items() if 'iOS-' in runtime
         for d in devices if re.fullmatch(r'iPhone \d+ Pro', d['name'])]
print(max(found)[2])"
