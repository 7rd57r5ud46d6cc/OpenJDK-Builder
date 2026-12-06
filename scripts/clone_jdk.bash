#!/bin/bash
set +e
# 拉取上游最新代码（即 JDK 29 开发版）
git clone --depth 1 https://github.com/openjdk/jdk.git openjdk || true
