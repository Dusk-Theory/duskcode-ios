# Added to vim's src/Makefile by build-native.sh (make -f Makefile -f objects.mk):
# compiles vim's object files and lists them, one absolute path per line, in objects.list
# for the framework's link, instead of linking a vim executable.
dusk-objects: $(OBJ) objects/version.o
	@printf '$(CURDIR)/%s\n' $(OBJ) >objects.list
