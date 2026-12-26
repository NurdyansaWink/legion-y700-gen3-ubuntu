#!/bin/sh
# TB321FU performance tuning (2026-12-24). Undo: systemctl disable tb321fu-perf.service
echo madvise > /sys/kernel/mm/transparent_hugepage/enabled
i=0; while [ ! -w /sys/class/devfreq/3d00000.gpu/min_freq ] && [ $i -lt 30 ]; do sleep 1; i=$((i+1)); done
echo 422000000 > /sys/class/devfreq/3d00000.gpu/min_freq
