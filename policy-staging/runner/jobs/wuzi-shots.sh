#!/bin/bash
# WhereWuzi: demo photos -> App Store screenshots -> captions.
sh "$HOME/Development/Active/Skadoodle/policy-staging/wuzi-photos-v2.sh" || echo "PHOTOS FAILED"
sh "$HOME/Development/Active/WhereWuzi/AppStore/reshoot-1.1.sh" || echo "RESHOOT FAILED"
sh "$HOME/Development/Active/WhereWuzi/AppStore/reshoot-1.1-captions.sh" || echo "CAPTIONS FAILED"
