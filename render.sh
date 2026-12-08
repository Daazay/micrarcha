#!/bin/sh
set -eu

cd "$(dirname "$0")"
set -- diagrams/*.puml
if [ ! -f "$1" ]; then
    echo "В diagrams/ пока нет файлов .puml"
    exit 0
fi

jar=.work/plantuml.jar
if [ ! -f "$jar" ]; then
    version=1.2025.4
    url="https://repo.maven.apache.org/maven2/net/sourceforge/plantuml/plantuml/$version/plantuml-$version.jar"
    mkdir -p .work
    temp_jar=$(mktemp .work/plantuml.XXXXXX)
    trap 'rm -f "$temp_jar"' EXIT
    curl --fail --location --show-error --output "$temp_jar" "$url"
    java -jar "$temp_jar" -version >/dev/null
    mv "$temp_jar" "$jar"
fi

for format in png svg; do
    java -jar "$jar" -charset UTF-8 -failfast2 "-t$format" "$@"
done
