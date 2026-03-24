#!/bin/bash

################################################################################
# clean_build.sh - Clean Build Artifacts
################################################################################
# Removes all build artifacts while preserving directory structure
################################################################################

# Color definitions
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}  Cleaning Build Artifacts${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

cd "${PROJECT_ROOT}"

# Count files before cleaning
WORK_FILES=$(find build/work -type f 2>/dev/null | wc -l)
WAVE_FILES=$(find build/waveforms -type f 2>/dev/null | wc -l)
REPORT_FILES=$(find build/reports -type f 2>/dev/null | wc -l)

echo "Files to remove:"
echo "  Work directory: ${WORK_FILES}"
echo "  Waveforms: ${WAVE_FILES}"
echo "  Reports: ${REPORT_FILES}"
echo ""

# Remove build artifacts
echo -e "${YELLOW}Removing build artifacts...${NC}"

# Clean work directory (compiled objects)
if [ -d "build/work" ]; then
    rm -rf build/work/*
    echo -e "${GREEN}✓${NC} Cleaned build/work/"
fi

# Clean waveform directory
if [ -d "build/waveforms" ]; then
    rm -f build/waveforms/*.vcd
    rm -f build/waveforms/*.fst
    echo -e "${GREEN}✓${NC} Cleaned build/waveforms/"
fi

# Clean reports directory
if [ -d "build/reports" ]; then
    rm -f build/reports/*
    echo -e "${GREEN}✓${NC} Cleaned build/reports/"
fi

# Remove GHDL temporary files from project root
rm -f *.o *.cf e~*.o 2>/dev/null
echo -e "${GREEN}✓${NC} Removed temporary files"

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  ✓ Clean Complete${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo "Directory structure preserved."
echo "Run ./scripts/build/compile_all.sh to rebuild."
echo ""

exit 0
