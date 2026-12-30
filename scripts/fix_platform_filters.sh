#!/bin/sh
# XcodeGen drops platformFilters on single-platform targets. Mark the iOS
# app's embedded widget appex and watch app as iOS-only so Mac Catalyst builds.
P="${1:-TravelRadio.xcodeproj/project.pbxproj}"
/usr/bin/sed -i '' -E \
  -e '/(TravelRadioWidgets\.appex in Embed Foundation Extensions|TravelRadioWatch\.app in Embed Watch Content) \*\/ = \{isa = PBXBuildFile;/{/platformFilter/!s/isa = PBXBuildFile;/isa = PBXBuildFile; platformFilter = ios;/;}' \
  "$P"
# Target dependencies of the iOS app on those two targets
/usr/bin/python3 -I - "$P" <<'PY'
import re,sys
p=sys.argv[1]; s=open(p).read()
names={}
for m in re.finditer(r'(\w{24}) /\* (TravelRadioWidgets|TravelRadioWatch) \*/ = \{\s*isa = PBXNativeTarget;',s): names[m.group(1)]=m.group(2)
def fix(m):
    blk=m.group(0)
    t=re.search(r'target = (\w{24})',blk)
    if t and t.group(1) in names and 'platformFilter' not in blk:
        blk=blk.replace('isa = PBXTargetDependency;','isa = PBXTargetDependency;\n\t\t\tplatformFilter = ios;')
    return blk
s=re.sub(r'\w{24} /\* PBXTargetDependency \*/ = \{[^}]*\};',fix,s)
open(p,'w').write(s)
PY
