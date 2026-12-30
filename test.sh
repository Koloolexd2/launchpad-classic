#!/bin/zsh
# Builds and runs both test programs side by side.
cd "${0:A:h}"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir $dir/ui
( swiftc -swift-version 5 Sources/Model.swift Tests/Model/main.swift -lsqlite3 -o $dir/modeltests && $dir/modeltests ) > $dir/model.log 2>&1 &
model=$!
( swiftc -swift-version 5 Sources/{Model,IconView,RootView}.swift Tests/UI/main.swift -lsqlite3 -o $dir/uitests && $dir/uitests $dir/ui ) > $dir/ui.log 2>&1 &
ui=$!
result=0
wait $model || result=1
wait $ui || result=1
cat $dir/model.log $dir/ui.log
exit $result
