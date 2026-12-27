# 内置过滤规则表

实现照抄这张表。来源与核对见[调研附录](research.md)。「旁边」指与它同一层，「里面」指它的下一层；不写标志的只看名称。名称不分大小写，注明的除外。直接放在个人目录、桌面、文稿、下载里的标志不算数。

误伤的代价比漏掉大：拿不准的不收。

## 网页前端 `web`

| 编号 | 认什么 | 标志 |
|---|---|---|
| `bower` | `bower_components`、`jspm_packages` | |
| `web-framework` | `.next`、`.nuxt`、`.nitro`、`.svelte-kit`、`.astro`、`.angular`、`.docusaurus` | |
| `web-tools` | `.turbo`、`.parcel-cache`、`.vite`、`.nyc_output`、`.fusebox`、`.expo`、`.metro`、`.vscode-test`、`.pnpm-store`、`.sass-cache` | |
| `web-output` | `.output`、`storybook-static`、`.temp`、`.cache` | 旁边 `package.json` |
| `web-nested` | `.nx/cache`、`.nx/workspace-data`、`.yarn/cache`、`.yarn/unplugged`、`.vitepress/cache`、`.vitepress/dist`、`.vuepress/dist` | |
| `web-dist` | `dist`，第一层的文件照收 | 旁边 `package.json` |
| `web-build` | `build` | 旁边 `package.json`，且里面 `asset-manifest.json` 或 `index.html` |
| `web-export` | `out` | 里面 `_next` |
| `web-coverage` | `coverage` | 里面 `lcov.info`、`coverage-final.json`、`coverage-summary.json`、`clover.xml`、`lcov-report` 任一 |
| `web-home` | `~/.npm/_cacache`、`~/.npm/_npx`、`~/.bun/install/cache`、`~/.yarn/berry/cache`、`~/Library/pnpm/store`、`~/.nvm/versions` | |

## Python `python`

| 编号 | 认什么 | 标志 |
|---|---|---|
| `py-cache` | `__pycache__`、`__pypackages__`、`.mypy_cache`、`.pytest_cache`、`.ruff_cache`、`.hypothesis`、`.pytype`、`.pyre`、`htmlcov`、`.ipynb_checkpoints` | |
| `py-tools` | `.tox`、`.nox`、`.eggs`、`.pybuilder`、`.pdm-build`、`site-packages`、后缀 `.egg-info` | |
| `py-venv` | `.venv`、`venv`、`env`、`.env` | 里面 `pyvenv.cfg` |
| `py-conda` | 任意名称 | 里面 `conda-meta/history`，且里面没有 `environment.yml`、`pyproject.toml`、`setup.py`、`package.json` |
| `py-dist` | `dist`，第一层的文件照收 | 旁边 `setup.py` 或 `pyproject.toml` |
| `py-build` | `build` | 旁边 `setup.py` |
| `py-home` | `~/.pyenv/versions`、`~/.local/share/uv/python`、`~/.local/share/uv/tools`、`~/.conda/pkgs`、`~/anaconda3/pkgs`、`~/miniconda3/pkgs`、`~/miniforge3/pkgs` | |

别的名称里有 `pyvenv.cfg` 不略过：有人把项目文件夹本身当环境用。

## Rust `rust`

| 编号 | 认什么 | 标志 |
|---|---|---|
| `rust-target` | `target` | 旁边 `Cargo.toml`，或里面 `.rustc_info.json` |
| `rust-home` | `~/.cargo/registry`、`~/.cargo/git`、`~/.rustup/toolchains` | |

## Go `go`

| 编号 | 认什么 | 标志 |
|---|---|---|
| `go-vendor` | `vendor` | 里面 `modules.txt`，且旁边 `go.mod` 或 `go.work` |
| `go-home` | `~/go/pkg/mod` | |

## Java 与安卓 `jvm`

| 编号 | 认什么 | 标志 |
|---|---|---|
| `gradle-project` | `.gradle`、`.kotlin`、`.cxx`、`.externalNativeBuild`；不含 `~/.gradle` 自己 | |
| `gradle-build` | `build` | 旁边 `build.gradle`、`build.gradle.kts`、`settings.gradle`、`settings.gradle.kts` 任一 |
| `jvm-target` | `target` | 旁边 `pom.xml`、`build.sbt`、`project.clj`、`deps.edn` 任一 |
| `jvm-tools` | `.bloop`、`.metals`、`.cpcache`、`.shadow-cljs` | |
| `idea-out` | `out` | 里面 `production`，且旁边 `.idea` |
| `jvm-home` | `~/.gradle/caches`、`~/.gradle/wrapper`、`~/.gradle/jdks`、`~/.gradle/daemon`、`~/.m2/repository`、`~/.sbt/boot`、`~/.konan`、`~/Library/Android/sdk`、`~/.android/avd` | |

## 苹果平台 `apple`

| 编号 | 认什么 | 标志 |
|---|---|---|
| `xcode-derived` | `DerivedData`、`xcuserdata` | |
| `xcode-build` | 任意名称 | 里面 `ModuleCache.noindex` 或 `CompilationCache.noindex`，且里面没有 `*.xcodeproj`、`*.xcworkspace`、`Package.swift` |
| `pods` | `Pods` | 旁边 `Podfile`，或里面 `Manifest.lock` |
| `carthage` | `Carthage/Build` | |
| `apple-home` | `~/Library/Developer/Xcode/DerivedData`、`~/Library/Developer/Xcode/DocumentationCache`、`~/Library/Developer/Xcode/*DeviceSupport`、`~/Library/Developer/CoreSimulator/Devices`、`~/.cocoapods/repos` | |

不略过 `Archives` 与 `Carthage/Checkouts`：前者是发布过的成品，后者可能有人在改。

## C 与 C++ `cpp`

| 编号 | 认什么 | 标志 |
|---|---|---|
| `cmake-named` | `CMakeFiles`、前缀 `cmake-build-`、`vcpkg_installed`、`.cache/clangd` | |
| `cmake-build` | `build`、前缀 `build-`、`out` | 里面 `CMakeCache.txt`，且里面没有 `CMakeLists.txt` |

## Flutter 与 Dart `dart`

| 编号 | 认什么 | 标志 |
|---|---|---|
| `dart-tool` | `.dart_tool` | |
| `flutter-build` | `build` | 旁边 `pubspec.yaml` |
| `dart-home` | `~/.pub-cache/hosted`、`~/.pub-cache/git`、`~/fvm/versions` | |

## 游戏引擎 `game`

| 编号 | 认什么 | 标志 |
|---|---|---|
| `unity` | `Library`、`Temp`、`Obj`、`Logs`、`MemoryCaptures`，**分大小写** | 旁边同时有 `Assets` 与 `ProjectSettings/ProjectVersion.txt` |
| `game-named` | `DerivedDataCache`、`.godot` | |

不略过 Unity 的 `Build`、`Builds`、`Recordings` 与 Unreal 的 `Saved`：那是成品、录屏和自动保存。

## 其他工具 `other`

| 编号 | 认什么 | 标志 |
|---|---|---|
| `vcs` | `.hg`、`.svn`、`.jj` | |
| `infra` | `.terraform`、`.terragrunt-cache`、`cdk.out`、`.vagrant` | |
| `dotnet` | `.vs`；`obj` 要有标志 | `obj` 里面 `project.assets.json` |
| `php-vendor` | `vendor` | 里面 `autoload.php`，且旁边 `composer.json` |
| `ruby-bundle` | `vendor/bundle` | |
| `functional` | `dist-newstyle`、`.stack-work`、`elm-stuff`、`.zig-cache`、`zig-cache`、`.elixir_ls`、`.lexical`、`_opam` | |
| `beam-build` | `_build`、`deps` | 旁边 `mix.exs` |
| `dune-build` | `_build` | 旁边 `dune-project` |
| `r-library` | `renv/library` | |
| `tagged` | 任意名称 | 里面 `CACHEDIR.TAG`，普通文件，开头是 `Signature: 8a477f597d28d172789f06886806bc55` |
| `other-home` | `~/.cache`、`~/Library/Caches`、`~/Library/Logs`、`~/.Trash`、`~/.nuget/packages`、`~/.ollama/models`、`~/.vscode/extensions`、`~/.cursor/extensions`、`~/.rbenv/versions`、`~/.stack/snapshots`、`~/.stack/programs`、`~/.vagrant.d/boxes`、`~/.minikube/cache`、`~/.kube/cache`、`~/OrbStack`、`~/Library/Containers/com.docker.docker/Data/vms`、`~/Library/Containers/*/Data/Library/Caches`、`~/Library/Group Containers/*/Library/Caches` | |

## 考虑过、不收的

| 名称 | 为什么 |
|---|---|
| `packages` | 网页单仓的全部源码常在里面 |
| `bin`、Unreal 的 `Binaries`、`Intermediate` | 标志是 `*.csproj`、`*.uproject`。监听与系统搜索拿不到整个文件夹的清单，认不了 |
| `.idea`、`.vscode`、`.github`、`.claude` | 是配置，不是缓存，由「隐藏文件夹」管 |
| 后缀 `.noindex` | 是「别让聚焦索引」的通用约定，用户会给自己的资料夹加 |
| `~/Library`、`Containers`、`Application Support` 整个 | 云盘与沙盒应用的真文件在里面 |
| `lib`、`logs`、`tmp`、`doc`、`pkg`、`Cache` | 普通词，又没有可靠标志 |
