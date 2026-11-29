CXX ?= g++
CXXFLAGS ?= -O2 -Wall -Wextra -Werror=return-type -fPIC -shared -fno-gnu-unique --std=c++23
HYPRLAND_CFLAGS := $(shell pkg-config --cflags hyprland)

TARGET := libsidr-minimize.so
INSTALL_DIR ?= $(HOME)/.local/share/hyprland-sidr

all: $(TARGET)

$(TARGET): main.cpp
	$(CXX) $(CXXFLAGS) $(HYPRLAND_CFLAGS) main.cpp -o $(TARGET)

install: $(TARGET)
	install -d "$(INSTALL_DIR)"
	install -m 0755 $(TARGET) "$(INSTALL_DIR)/$(TARGET)"

clean:
	rm -f $(TARGET)

.PHONY: all install clean
