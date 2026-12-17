#!/bin/bash
# Run against a local Aimmy checkout without building the Windows application.
set -eu
if [ "$#" -ne 1 ]; then
    echo "Usage: $0 /path/to/Aimmy" >&2
    exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
upstream=$(cd "$1/Aimmy2" && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/aimmy-check.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
cd "$scratch"

for path in AILogic/{PredictionManager,AimCoordinates,StickyAimSelector,Prediction}.cs InputLogic/{MovementPaths,PointerMotion}.cs; do
    ln -s "$upstream/$path" .
done
# This helper is embedded in the Windows ONNX decoder. Extract the original
# geometry function without bringing in the Microsoft.ML runtime dependency.
{
    echo 'using System.Drawing; namespace Aimmy2.AILogic; internal static class PredictionFilter {'
    sed -n '/internal static float IntersectionOverUnion/,/^        }$/p' "$upstream/AILogic/PredictionFilter.cs"
    echo '}'
} > IoU.cs
cp "$here/Reference.cs" .
cat > CoreCheck.csproj <<'XML'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net10.0</TargetFramework>
    <OutputType>Exe</OutputType>
    <ImplicitUsings>enable</ImplicitUsings>
    <Nullable>enable</Nullable>
    <UseSharedCompilation>false</UseSharedCompilation>
  </PropertyGroup>
</Project>
XML
echo '<configuration><packageSources><clear /></packageSources></configuration>' > NuGet.Config
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_CLI_HOME="$scratch/dotnet" DOTNET_NOLOGO=1
dotnet build --configfile NuGet.Config --disable-build-servers -v quiet
dotnet bin/Debug/net10.0/CoreCheck.dll > upstream.txt
swiftc "$here"/../../Sources/AimCore/*.swift "$here/main.swift" -o corecheck
./corecheck < upstream.txt
