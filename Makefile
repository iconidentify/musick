# MUSICK - SNES Electronic Beat Maker
# Build system

CA65 = ca65
LD65 = ld65
PYTHON = python3

ROM = musick.sfc
OBJ = src/main.o
CFG = lorom.cfg

GENDATA = tools/gendata.py
DATA_FILES = data/spc_payload.bin data/tiles.bin data/palettes.bin data/pitchtable.bin

.PHONY: all clean run

all: $(ROM)

# Generate binary data (samples, tiles, palettes, SPC driver)
$(DATA_FILES): $(GENDATA)
	$(PYTHON) $(GENDATA)

# Assemble
src/main.o: src/main.asm src/snes.inc $(DATA_FILES)
	$(CA65) --cpu 65816 -o $@ $<

# Link
$(ROM): $(OBJ) $(CFG)
	$(LD65) -C $(CFG) -o $@ $(OBJ)
	$(PYTHON) tools/fixchecksum.py $@

run: $(ROM)
	open -a Snes9x $(ROM)

clean:
	rm -f $(ROM) src/*.o data/*.bin
