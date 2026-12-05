# Builds the game: the C chess engine (c/) for the device and the
# Simulator, then the Lua game in src/ into Chess.pdx.
#
#   make              device + Simulator build -> Chess.pdx
#   make simulator    Simulator only (faster)
#   make clean
#
# Uses the Playdate SDK's C build rules, which expect the Lua sources in a
# folder called Source; Source is a symlink to src.

HEAP_SIZE  = 8388208
STACK_SIZE = 61800

PRODUCT = Chess.pdx

SDK = ${PLAYDATE_SDK_PATH}
ifeq ($(SDK),)
	SDK = $(shell egrep '^\s*SDKRoot' ~/.Playdate/config | head -n 1 | cut -c9-)
endif
ifeq ($(SDK),)
$(error SDK path not found; set ENV value PLAYDATE_SDK_PATH)
endif

VPATH += c c/ethereal

SRC = \
	c/main.c \
	c/ethereal_api.c \
	c/engine_task.c \
	$(wildcard c/ethereal/*.c)

UINCDIR = c c/ethereal

# ETHEREAL_PLAYDATE: use the Playdate clock; NDEBUG: no asserts in the engine
# ETHEREAL_OPTIONS: Playdate speed-ups that keep results identical (see
# c/ethereal/attacks.c); the benchmark can build without them to compare
ETHEREAL_OPTIONS ?= -DETHEREAL_RAY_ATTACKS=1
UDEFS = -DETHEREAL_PLAYDATE=1 -DNDEBUG $(ETHEREAL_OPTIONS)

include $(SDK)/C_API/buildsupport/common.mk

# The SDK builds the Simulator library unoptimized and without UDEFS
CLANGFLAGS += -O2 -DETHEREAL_PLAYDATE=1 -DNDEBUG $(ETHEREAL_OPTIONS) -Wno-deprecated-non-prototype
