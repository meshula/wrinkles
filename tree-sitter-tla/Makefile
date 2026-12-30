PARSER = parser/wrinkles_tla.so

.PHONY: all test test-lazy samples
all: $(PARSER)

src/parser.c: grammar.js tree-sitter.json
	tree-sitter generate

$(PARSER): src/parser.c
	mkdir -p parser
	$(CC) -O3 -fPIC -shared -Isrc $(CFLAGS) $< -o $@

test: $(PARSER)
	tree-sitter test
	nvim --headless -u NONE -i NONE -l test/nvim.lua

test-lazy: $(PARSER)
	nvim --headless -n -u NONE -i NONE -l test/lazy.lua repo
	nvim --headless -n -u NONE -i NONE -l test/lazy.lua alias
	nvim --headless -n -u NONE -i NONE -l test/lazy.lua

samples: $(PARSER)
	tree-sitter parse --lib-path $(PARSER) --lang-name wrinkles_tla -qs \
		../test_files/*.tla ../otio_sample_data/*.tla ../production_test_files/*.tla
