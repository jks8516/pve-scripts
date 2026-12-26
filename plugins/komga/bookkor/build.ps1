# Build the Bookkor Komga plugin JAR (javac only, no gradle).
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

Remove-Item -Recurse -Force out -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force out | Out-Null

$stubs = Get-ChildItem -Recurse stub-src -Filter *.java | ForEach-Object FullName
$srcs  = Get-ChildItem -Recurse src -Filter *.java | ForEach-Object FullName
javac -encoding UTF-8 -d out @stubs @srcs
if ($LASTEXITCODE -ne 0) { throw "javac failed" }

Copy-Item -Recurse src\META-INF out\
# stub classes must NOT ship: SPI + Jackson come from Komga's parent class loader
Remove-Item -Recurse -Force out\org, out\com\fasterxml -ErrorAction SilentlyContinue

jar --create --file bookkor-komga-plugin-1.0.0.jar -C out com -C out META-INF
jar --list --file bookkor-komga-plugin-1.0.0.jar
Write-Output "OK: bookkor-komga-plugin-1.0.0.jar"
