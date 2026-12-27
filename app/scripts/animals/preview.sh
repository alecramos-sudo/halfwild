#!/bin/zsh
# Draws an animal on this Mac, without the app: its real simulation and its real shader.
#
#   app/scripts/animals/preview.sh Orca /tmp/orca            a turn, dawn to night, as orca-<hour>.png
#   app/scripts/animals/preview.sh Orca /tmp/orca --film     and frame by frame, as orca-film/0001.png on
#
# A sheet shows a turn from left to right and down: the opening, four steps, the answer, the rest.
emulate -R zsh
setopt err_exit pipe_fail
here=${0:A:h}; world=$here/../../Agent/World; name=$1; out=${2:A}; film=${3:-}
[[ -n $name && -n $2 && -f $world/IslandPixel${name}.metal ]] || { print -u2 "preview.sh <Name> <where> [--film]"; exit 1 }
work=$(mktemp -d); trap 'rm -rf $work' EXIT
cp $world/*.h $world/IslandPixel*.metal $work/
# A kernel can call the shader once it isn't marked for SwiftUI, and only this one is needed.
sed -i '' 's/\[\[ stitchable \]\] //; s/^TALK_SCENE(.*$//' $work/IslandPixel*.metal
cat > $work/draw.metal <<M
#include "IslandPixel${name}.metal"
struct Shot { float4 sun, moon, night, place; int count; };
kernel void draw(texture2d<float, access::write> to [[texture(0)]], constant Shot &s [[buffer(0)]],
                 device const float *field [[buffer(1)]], uint2 at [[thread_position_in_grid]]) {
    to.write(float4(islandPixel${name}(float2(at) + 0.5, half4(0), s.sun, s.moon, s.night, s.place, field, s.count)), at);
}
M
TOOLCHAINS=Metal xcrun metal -O2 -o $work/draw.metallib $work/draw.metal
print "typealias Animal = IslandPixel${name}Sim" > $work/animal.swift
sims=($world/IslandPixel${name}Sim.swift)
base=$(sed -nE "s/^(final )?class IslandPixel${name}Sim: (IslandPixel[A-Za-z]+Sim) .*/\\2/p" $sims[1])
[[ -n $base ]] && sims+=($world/$base.swift)
xcrun swiftc -O -swift-version 6 -o $work/preview $here/preview/main.swift $work/animal.swift \
  $world/IslandSimulation.swift $world/TalkTrail.swift $sims
$work/preview $work/draw.metallib $out $film
