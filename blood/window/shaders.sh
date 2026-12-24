#!/bin/sh
# Compiles the shaders into shaders_win.h, which is checked in. Run it after changing an .hlsl file.
# FXC is the Windows SDK's compiler.
set -e
cd "$(dirname "$0")"
FXC=${FXC:-$(ls -d "/c/Program Files (x86)/Windows Kits/10/bin/"*/x64/fxc.exe | tail -1)}
out=shaders_win.h
echo "// Made by shaders.sh from shaders.hlsl and color_text_raster.hlsl. Do not edit." > $out
compile() {
    MSYS_NO_PATHCONV=1 "$FXC" /nologo /O3 /T "$1" /E "$2" /Vn "$3" /Fh shaders.tmp "$4" > /dev/null
    # Only the bytes: the listing in front of them would be thousands of lines.
    sed -n '/^const BYTE/,$p' shaders.tmp | tr -d '\r\n ' | sed 's/constBYTE/static const unsigned char /; s/;$/;\n/' | sed 's/\(\([^,]*,\)\{64\}\)/\1\n/g' >> $out
    rm shaders.tmp
}
for name in quad shadow underline path_rasterization path_sprite monochrome_sprite polychrome_sprite; do
    compile vs_4_1 ${name}_vertex ${name}_vs shaders.hlsl
    compile ps_4_1 ${name}_fragment ${name}_ps shaders.hlsl
done
compile vs_4_1 emoji_rasterization_vertex emoji_vs color_text_raster.hlsl
compile ps_4_1 emoji_rasterization_fragment emoji_ps color_text_raster.hlsl
