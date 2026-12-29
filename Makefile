# 本地统一入口。T 是包测试的目标名，S 是应用测试的套件类型名。
PKG := swift test --package-path Packages/Toolkit
# 只支持 Apple 芯片；不写 ARCHS 时 Release 会连 x86_64 一起编。
XCB := xcodebuild -scheme Popdo -destination 'platform=macOS,arch=arm64' ARCHS=arm64

.PHONY: check test app-test build

# 依赖方向、用词、多语言、组件清单。不弹窗，随时能跑。
check:
	$(PKG) --filter '^ContractsTests\.|组合清单|登记检查|错误导入'

# 例：make test T=OCRFlowTests，几个用 | 隔开并加引号。
test:
	@test -n "$(T)" || { echo '要写测试目标，如 make test T=OCRFlowTests'; exit 2; }
	$(PKG) --filter '^($(T))\.'

# 例：make app-test S=分层菜单
app-test:
	@test -n "$(S)" || { echo '要写套件名，如 make app-test S=分层菜单'; exit 2; }
	$(XCB) -derivedDataPath build/DerivedData test -only-testing:AppTests/$(S)

build:
	$(XCB) -configuration Release -derivedDataPath build/release build
