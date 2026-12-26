# 本机 macOS 构建（无 Mac 时走 GitHub Actions，见 .github/workflows/build.yml）
SDK := $(shell xcrun --sdk iphoneos --show-sdk-path)

CodaDurationTweak.dylib: src/CodaDurationTweak.m
	clang -dynamiclib -arch arm64 \
		-isysroot $(SDK) \
		-miphoneos-version-min=16.0 \
		-fobjc-arc -O2 -Wall \
		-install_name @executable_path/Frameworks/CodaDurationTweak.dylib \
		-framework Foundation -framework UIKit \
		-framework MediaPlayer -framework Security \
		-o $@ $<

clean:
	rm -f CodaDurationTweak.dylib
