# Changelog

## [1.14.0](https://github.com/wsdjeg/chat.nvim/compare/v1.13.0...v1.14.0) (2027-01-02)


### ⚠ BREAKING CHANGES

* **tools:** a tool call is refused when the path is outside the session's `allowed_paths`, even if `allowed_path` covers it. Narrowing `allowed_path` at runtime also no longer tightens a session that already has a list; `/cwd` is what recomputes it.
* **sessions:** a session is confined to its own working directory instead of the whole `allowed_path` tree. Two sessions in sibling directories no longer see each other's files even though the configured root covers both, and a session whose cwd is outside the configured tree loses all file tool access until `/cwd` moves it back inside.

### Features

* **asr:** add DeepSeek speech-to-text engine ([906c465](https://github.com/wsdjeg/chat.nvim/commit/906c465786b88ceddec3ca6324d9123163a7f2c4))
* **asr:** add qwen, baidu and tencent cloud ASR engines ([ee9a04c](https://github.com/wsdjeg/chat.nvim/commit/ee9a04c66d0211f5a55114b72143e3f741f7f624))
* **asr:** default the speech recognition engine to deepseek ([93cae7b](https://github.com/wsdjeg/chat.nvim/commit/93cae7b0d446384ab4d7989bc197fdafa7eb0663))
* **asr:** select engine per request and per session ([139259a](https://github.com/wsdjeg/chat.nvim/commit/139259af9308e02eb124472f7e8147603b89c50e))
* **http:** add backward paging to GET /logs ([fe3b125](https://github.com/wsdjeg/chat.nvim/commit/fe3b12581da70fecf4f758314ea55ec37f318231))
* **http:** add GET /session/:id/file to read back uploaded files ([d147501](https://github.com/wsdjeg/chat.nvim/commit/d147501fa32c204fc7a6c4cd208fb23905c6459a))
* **http:** add incremental log polling cursor to GET /logs ([d7c696a](https://github.com/wsdjeg/chat.nvim/commit/d7c696af59bb4676311b20d6bc6a34fb7a4ee4d7))
* **http:** add POST /asr speech recognition endpoint ([9512f65](https://github.com/wsdjeg/chat.nvim/commit/9512f6508c9efe3b90c49eaa0ed09b6bfedf672f))
* **images:** add multimodal image input via /image and POST / ([ab3256a](https://github.com/wsdjeg/chat.nvim/commit/ab3256ad64435f3ac2db8675bd275e447488217e))
* **lark:** add HTTP API user authorization login flow ([b2ad24b](https://github.com/wsdjeg/chat.nvim/commit/b2ad24b6c040a7867d7ed9bdb09ebdad48be3c35))
* **preview:** render ATX markdown headings in the HTML preview ([4d690f7](https://github.com/wsdjeg/chat.nvim/commit/4d690f7c2200b0a531a0a7ac7a315acd1d375952))
* **preview:** render markdown tables and page the HTML preview ([53c8ecb](https://github.com/wsdjeg/chat.nvim/commit/53c8ecb32dbd3ae9525f9c923bb9b91a01a1090b))
* **quota:** show the monthly window for OpenCode Go ([16ff901](https://github.com/wsdjeg/chat.nvim/commit/16ff901158df48f5668305c9753157792251290e))
* **retry:** auto-retry API rate-limit errors with backoff ([07bcddc](https://github.com/wsdjeg/chat.nvim/commit/07bcddc5373b766d3e6af65f1a2ed5b9cfbfdd91))
* **retry:** auto-retry replies that carried only reasoning content ([ad4148d](https://github.com/wsdjeg/chat.nvim/commit/ad4148d4cd68c9436d9629f375e2ed5f8af9862c))
* **sessions:** add access whitelist for cross-session messaging ([fdfcca3](https://github.com/wsdjeg/chat.nvim/commit/fdfcca3445bd0ab17e0b37839208a47964b4d9b5))
* **sessions:** confine each session to its own allowed_paths ([830ba81](https://github.com/wsdjeg/chat.nvim/commit/830ba81007b7c725fd4a7a5735499d2a30a7fd93))
* **skills:** answer /session-allow grants and listing as multi-line notices ([4886c13](https://github.com/wsdjeg/chat.nvim/commit/4886c130cce5cb561cf26850a8293069bdd41620))
* **skills:** append /session-allow listing as a notice line ([2a9094a](https://github.com/wsdjeg/chat.nvim/commit/2a9094a7f5f2d458d760b47bc3d926d22130ee55))
* **skills:** show session titles in the /session-allow whitelist listing ([07bcf7c](https://github.com/wsdjeg/chat.nvim/commit/07bcf7c8dc3febae85ff87de047d04ee73619417))
* **tools:** add get_session_reply to read another session's reply ([8f1875b](https://github.com/wsdjeg/chat.nvim/commit/8f1875b799c49493a80211bf4488e4df2f105aa9))


### Bug Fixes

* **git:** strip model-invented AI attribution trailers ([7282dfc](https://github.com/wsdjeg/chat.nvim/commit/7282dfce859305d4ecf7fa81fbabd8c98872991b))
* **make:** reject make args that turn the tool into a shell ([3f8d129](https://github.com/wsdjeg/chat.nvim/commit/3f8d1296cbedb4a062aa88e3f47852c72f6a02ea))
* **preview:** pair inline code spans by backtick run length ([ea9f562](https://github.com/wsdjeg/chat.nvim/commit/ea9f562c8da60496381e398defcb6f0201a376ab))
* **protocol:** degrade missing history images instead of failing every request ([fd1d40c](https://github.com/wsdjeg/chat.nvim/commit/fd1d40c555879b0ed49501540c5ccca44565d25c))
* **providers:** pin HTTP/1.1 on opencode to avoid curl exit 92 ([be333e2](https://github.com/wsdjeg/chat.nvim/commit/be333e258b3ab6a02bba174a971d34b2c3843699))
* **sessions:** stop one session from reaching another's private workspace ([4717b46](https://github.com/wsdjeg/chat.nvim/commit/4717b466a4a8ddc37bd5cc60d50191833b5cbf9e))
* **tools:** accept a single file as search_text target ([218808a](https://github.com/wsdjeg/chat.nvim/commit/218808a2c2f6c0208f8418ae078adfc7685cf655))


### Code Refactoring

* **tools:** enforce session allowed_paths instead of config allowed_path ([f0292f2](https://github.com/wsdjeg/chat.nvim/commit/f0292f29ad03ae9b87c89c2ca95a35c3bd366df3))


### Documentation

* **asr:** fix stale references and fill gaps ([25a64b7](https://github.com/wsdjeg/chat.nvim/commit/25a64b729ded4e6666bccc572fcaf735285bb95f))
* **ideas:** record ASR subsystem design in the ideas pool ([b87781b](https://github.com/wsdjeg/chat.nvim/commit/b87781b031b59d0bc01baab40841cf1e709bf769))
* **ideas:** record multimodal image input design ([4176b11](https://github.com/wsdjeg/chat.nvim/commit/4176b118d3ec0aa745e35a4742bd191fd494fccd))
* **site:** whitelist-only robots.txt and feed/sitemap discovery links ([3e89ac7](https://github.com/wsdjeg/chat.nvim/commit/3e89ac785dee55b2695af1a4e0e5c5579f2e4217))
* **tools:** make the plan tool introduction state multi-step usage ([d658610](https://github.com/wsdjeg/chat.nvim/commit/d658610b49ded44648424e0eff98b4a355b0cd44))


### Tests

* **asr:** add whisper_cpp engine spec ([d13ed5b](https://github.com/wsdjeg/chat.nvim/commit/d13ed5b2f10a2074a8c098c43a56e348443dadb4))
* **asr:** normalize path separators when comparing whisper.cpp argv ([a09d4c4](https://github.com/wsdjeg/chat.nvim/commit/a09d4c4306567481c101155911201f69f325804a))
* **providers:** scope display_name spec to this repository ([1df1a0a](https://github.com/wsdjeg/chat.nvim/commit/1df1a0a9e59847cef9cb1b9523eff0ca162e0135))


### Chores

* pin the next release to 1.14.0 ([51b3a4f](https://github.com/wsdjeg/chat.nvim/commit/51b3a4f731bad5e357f1c0ae92fecdcb9cad9c4a))

## [1.13.0](https://github.com/wsdjeg/chat.nvim/compare/v1.12.0...v1.13.0) (2026-12-19)


### Features

* **bridge:** bind the current session to a single platform chat ([56ec11b](https://github.com/wsdjeg/chat.nvim/commit/56ec11be60a4a74c3aad8068ab39a1a9b6072df7))
* **config:** add icons table for the terminal UI ([a1d76e1](https://github.com/wsdjeg/chat.nvim/commit/a1d76e14118b8becc5bc1a297bbdb9010c1c8a9a))
* **config:** default reasoning_effort to high ([de1e616](https://github.com/wsdjeg/chat.nvim/commit/de1e616efb9af5e3bfbf32cc23c53a41ddca0ab3))
* **deepseek:** forward reasoning_effort for thinking depth ([93c2fee](https://github.com/wsdjeg/chat.nvim/commit/93c2feedf433436c74c5d9defc6a48e35900f883))
* **http:** add reasoning effort endpoint for sessions ([39af9bd](https://github.com/wsdjeg/chat.nvim/commit/39af9bd1a2f6d041b428100f72dca09d9851fae6))
* **http:** add SSE endpoint streaming unfinished session messages ([bfb122e](https://github.com/wsdjeg/chat.nvim/commit/bfb122e26204e4f96fb7e2b4b8a0b125b3118942))
* **http:** expose the session trash over HTTP ([13f8517](https://github.com/wsdjeg/chat.nvim/commit/13f8517690976fe7e118a6362499d58ddddd3466))
* **integrations:** show session cwd in /session binding confirmation ([c7242b1](https://github.com/wsdjeg/chat.nvim/commit/c7242b10092328f5bebbe1bc631b3984c3187851))
* **lark:** support user_access_token for the bitable tool ([09f24ec](https://github.com/wsdjeg/chat.nvim/commit/09f24ec40710787b63f7f2e33473cfdd90d085a2))
* **lark:** track poll health per container and allow dropping a dead chat ([7974685](https://github.com/wsdjeg/chat.nvim/commit/79746853075fd8167ed54ac8a8c3a80b4e7f3677))
* **picker:** add chat_container source for chats and poll health ([7132bc2](https://github.com/wsdjeg/chat.nvim/commit/7132bc26e778e98223dd8a609ca4f3777ffc1751))
* **picker:** keep chat_trash open while purging deleted sessions ([e7ae375](https://github.com/wsdjeg/chat.nvim/commit/e7ae375ef51f0d1d7496406afb2a1116379349f9))
* **providers:** add bigmodel_coding_plan provider ([1466d5d](https://github.com/wsdjeg/chat.nvim/commit/1466d5d3f03d7669e94993179b098bc44f5ac6cf))
* **providers:** add deepseek-v4.1-flash-1214 to volcengine coding plan ([944046d](https://github.com/wsdjeg/chat.nvim/commit/944046db023a6a171813f1c2edc18ec0b7783317))
* **providers:** add minimax provider ([95f26db](https://github.com/wsdjeg/chat.nvim/commit/95f26db78db8f0f247c2d5bad7a9d7be148b533f))
* **providers:** add OpenCode Console and OpenCode Go ([a0dbeca](https://github.com/wsdjeg/chat.nvim/commit/a0dbeca0ff3b66d1a1905058777b0a0bccbdc014))
* **providers:** align standard bigmodel with coding-plan streaming flags ([9b5503b](https://github.com/wsdjeg/chat.nvim/commit/9b5503baf1bc853b727612648637804495e54afa))
* **providers:** forward reasoning_effort to openai and volcengine ([77a91f2](https://github.com/wsdjeg/chat.nvim/commit/77a91f200833e06767be7a2a78c388566219a115))
* **providers:** forward reasoning_effort to volcengine_coding_plan ([4e69930](https://github.com/wsdjeg/chat.nvim/commit/4e699302f7387d6a95dd337758cff12590c17be8))
* **providers:** give every built-in provider a display name ([66f33b2](https://github.com/wsdjeg/chat.nvim/commit/66f33b23d8c71183c05cdc27e7aa533ef45bae82))
* **providers:** give minimax_m_plan a MiniMax M Plan display name ([b13267b](https://github.com/wsdjeg/chat.nvim/commit/b13267b28569c1c8d3594e4269a966ca22d66f9a))
* **providers:** refresh volcengine coding plan model list ([830fb95](https://github.com/wsdjeg/chat.nvim/commit/830fb95f1e557c5d5e1126f97d55a660954ff613))
* **providers:** render a display_name in the six presentation surfaces ([0916250](https://github.com/wsdjeg/chat.nvim/commit/0916250682b71c113ad3b2c47732dd30b562dd31))
* **providers:** restore deepseek-v4.1-flash in Volcengine Coding Plan ([504b52a](https://github.com/wsdjeg/chat.nvim/commit/504b52a25ead1e6e50e411f3162583f57db2cb40))
* **providers:** split MiniMax M Plan into its own minimax_m_plan provider ([46f5e3f](https://github.com/wsdjeg/chat.nvim/commit/46f5e3f262bcf1830831442f5c4f439b1995ce03))
* **queue:** carry message origin through the queue ([f726fe7](https://github.com/wsdjeg/chat.nvim/commit/f726fe7ad72a5a0bbe9c1243f6fed12de663de92))
* **quota:** expose subscription meters over GET /quota ([c5a23e8](https://github.com/wsdjeg/chat.nvim/commit/c5a23e87d72924bb9021a12c5765ae30af8b66d4))
* **quota:** show 5h/7d meters for BigModel Coding Plan ([6c63ad7](https://github.com/wsdjeg/chat.nvim/commit/6c63ad734769fabde828490139f814d581de6fa0))
* **quota:** show 5h/7d meters for MiniMax M Plan ([dfa98ab](https://github.com/wsdjeg/chat.nvim/commit/dfa98ab766262262631c80341a8617dec8e1b594))
* **quota:** show 5h/7d subscription meters in the prompt title ([6163778](https://github.com/wsdjeg/chat.nvim/commit/6163778920e2f412a24b7b5fb4e38343661b8a8e))
* **quota:** show account balance as a meter alongside usage windows ([47f60b5](https://github.com/wsdjeg/chat.nvim/commit/47f60b5e67d41d6135f845be05f31678821470ae))
* **result:** page the result window instead of rendering all messages ([b019f82](https://github.com/wsdjeg/chat.nvim/commit/b019f82c18ae30956599c3473107678ed77ab82d))
* **sessions:** soft-delete sessions into a restorable trash ([da5afd4](https://github.com/wsdjeg/chat.nvim/commit/da5afd4ebac2d140c9684e585ba257c612c14135))
* **skills:** add /restart to restart Neovim via :restart ([8236749](https://github.com/wsdjeg/chat.nvim/commit/8236749a90b6fbbd7fa0a1d4b7d15c38bff2df22))
* **skills:** allow /restart from remote callers ([2d53022](https://github.com/wsdjeg/chat.nvim/commit/2d53022b082b51013e229e562b8556053c5ab5db))
* **sse:** include streaming tool calls in the snapshot ([4f80142](https://github.com/wsdjeg/chat.nvim/commit/4f801429d9ee8bab9ed48cd6e1d99ddaba05612f))
* **tools:** cap get_history result by byte budget ([2f50660](https://github.com/wsdjeg/chat.nvim/commit/2f50660c793d165f8159e4699601fecca0dc3cb9))
* **tools:** classify get_history records and unify response shape ([f1ba472](https://github.com/wsdjeg/chat.nvim/commit/f1ba4729660816753fc79a04429b28d9d359ef98))
* **tools:** complete get_history result semantics ([bd02acc](https://github.com/wsdjeg/chat.nvim/commit/bd02acc2866f12c50c9af11e249b30bed27ef580))
* **tools:** make get_history byte budget configurable ([82a2c25](https://github.com/wsdjeg/chat.nvim/commit/82a2c25a99f9842f8a4ab9d1c3cd599ebb12ac4f))
* **ui:** render multi-line tool message as a blockquote under the header ([bfa4cde](https://github.com/wsdjeg/chat.nvim/commit/bfa4cde540aaa5ae19fab08a5c8c994c90d95ad9))
* **weixin:** add :Chat weixin login|status|logout commands ([5239c0f](https://github.com/wsdjeg/chat.nvim/commit/5239c0fa64b97e484fee97121775b7e3da6987d2))
* **windows:** add &lt;M-b&gt; to jump result window cursor to last line ([034688a](https://github.com/wsdjeg/chat.nvim/commit/034688abe279a019097f397dbcba893c873a3a49))
* **windows:** complete skill names and skill args in the prompt window ([28bfc97](https://github.com/wsdjeg/chat.nvim/commit/28bfc9789c815221b313e413d890348ff2a93d32))
* **windows:** show provider, model and reasoning effort as separate pills ([6c0407f](https://github.com/wsdjeg/chat.nvim/commit/6c0407fa6207d943a545649beabe798468bbc268))


### Bug Fixes

* **complete:** reuse cached context in the second completefunc phase ([04d4466](https://github.com/wsdjeg/chat.nvim/commit/04d4466c4a83001f0437fb675bc0544f7086a6e4))
* **context:** make truncation notice consistent and page backwards ([5623ff1](https://github.com/wsdjeg/chat.nvim/commit/5623ff1ce687c2ff8b56c324c44ace77cd1d0285))
* **docs:** declare bigdecimal so Jekyll builds on Ruby 3.4 ([687e9e5](https://github.com/wsdjeg/chat.nvim/commit/687e9e5032ae6fce79190827c7395fbee602e9b9))
* **http:** report 409 when model change is refused mid-stream ([d1f3d65](https://github.com/wsdjeg/chat.nvim/commit/d1f3d65c757b23c9366329379df9215c03e4c0e7))
* **integrations:** reject a platform name as a chat id ([112ebd5](https://github.com/wsdjeg/chat.nvim/commit/112ebd5e60bc9283112dc11a15553d7a3004b5df))
* **lark:** close in-flight request watchdogs on disconnect ([9022ea4](https://github.com/wsdjeg/chat.nvim/commit/9022ea4fb5fcccd4447fc8a7ea15952962584420))
* **lark:** escape & in browser URL only where cmd.exe parses it ([563dafb](https://github.com/wsdjeg/chat.nvim/commit/563dafb8142bde6b293e9188aef46043814ca11c))
* **lark:** keep the whole authorize URL when opening the browser ([711105e](https://github.com/wsdjeg/chat.nvim/commit/711105eeef123af5650fb81418b5fc5abd516647))
* **lark:** open the consent page on Termux via an existing opener ([f110545](https://github.com/wsdjeg/chat.nvim/commit/f11054512d17fc15d0efbb5edc3c4677ed3def7a))
* **memory:** close implementation gaps in the three-tier memory system ([d7a1329](https://github.com/wsdjeg/chat.nvim/commit/d7a1329453d90c9d38d101c2f5c0037a1e05572f))
* **memory:** close remaining similarity, merge, timer and load-order gaps ([27ba5f4](https://github.com/wsdjeg/chat.nvim/commit/27ba5f4507e8df269dd7a09f85c8fec7c22fd481))
* **preview:** keep messages inside the viewport on mobile ([d444b3f](https://github.com/wsdjeg/chat.nvim/commit/d444b3f1e07e4df6b6d7a77d4722a0305bde2585))
* **protocol:** support openrouter reasoning field and ignore sse comments ([7e5b472](https://github.com/wsdjeg/chat.nvim/commit/7e5b4729f4fa7e021214c237044cc9879c06f9cc))
* **providers:** correct Volcengine Coding Plan per-model output ceilings ([17386c8](https://github.com/wsdjeg/chat.nvim/commit/17386c8be7917280de08fdb8bfc886cb0396171c))
* **providers:** fetch ollama models asynchronously to avoid blocking ([8e77132](https://github.com/wsdjeg/chat.nvim/commit/8e77132577edca7a35d0891ffad4c1d1022be0c7))
* **provider:** validate provider names and report the model after a switch ([6f780b6](https://github.com/wsdjeg/chat.nvim/commit/6f780b69b3b3d75466a97a011d4b546de2785c14))
* **scheduler:** make init idempotent and purge expired tasks ([e46dc3e](https://github.com/wsdjeg/chat.nvim/commit/e46dc3e1c3ca00de37aea15d8d368e9ac56fc87e))
* **sessions:** backfill reasoning_effort when loading old caches ([99e82fd](https://github.com/wsdjeg/chat.nvim/commit/99e82fd8984e34488df66ebb242042a2869526fe))
* **sessions:** surface request-start failures as error messages ([7d9faa5](https://github.com/wsdjeg/chat.nvim/commit/7d9faa5a9998e5103345795882d11b905b8304ae))
* **skills:** never append state receipts to the message list ([53ba596](https://github.com/wsdjeg/chat.nvim/commit/53ba59653f247d72639f2c5cdaa8dfc8211e14cd))
* **skills:** redraw result title on /title and resolve /cwd against session cwd ([847bf4b](https://github.com/wsdjeg/chat.nvim/commit/847bf4bae065d8a7897d0ed0e57a7b7b14eb97c7))
* **skills:** route receipts by origin so remote callers get feedback ([6c57eae](https://github.com/wsdjeg/chat.nvim/commit/6c57eae81c21440e6b8ef8a6511d8eca8f942b62))
* **skills:** use a single output channel per skill ([1bf8a91](https://github.com/wsdjeg/chat.nvim/commit/1bf8a9111f7bd35087f92f2c2e9e8cff6a503a2a))
* **title:** join pill values with a middle dot instead of a pipe ([a898e69](https://github.com/wsdjeg/chat.nvim/commit/a898e698ed48b8957e50d0e51a1da95955eef816))
* **tools:** reject str_replace when new_str is omitted ([f1b2da4](https://github.com/wsdjeg/chat.nvim/commit/f1b2da4c1cac6fea03c9937a1f0e366cfa52109a))
* **util:** swallow Keyboard interrupt escaping buf_set_lines ([6052e94](https://github.com/wsdjeg/chat.nvim/commit/6052e9421a6e96b9fefe8f8d063d3e78f1463de4))
* **weixin:** deliver voice messages when WeChat returns no transcript ([f4c117f](https://github.com/wsdjeg/chat.nvim/commit/f4c117fd7a67ce213c972bd015c4cb3aed32de8d))


### Code Refactoring

* **quota:** let providers declare their own usage meters ([6d37aa6](https://github.com/wsdjeg/chat.nvim/commit/6d37aa61ab00675e3faa5fc7afe996d7d7843e9f))
* **windows:** drop :Chat complete tracing scaffolding ([2006976](https://github.com/wsdjeg/chat.nvim/commit/2006976ffc574a4078cf237278750918abb960f0))


### Performance Improvements

* **picker:** render only the newest page in chat previews ([9c95b68](https://github.com/wsdjeg/chat.nvim/commit/9c95b68f2ead4026dc12f664bc5e08c88fd417d1))


### Documentation

* **agents:** add documentation sync matrix and blocking gate ([8203e8c](https://github.com/wsdjeg/chat.nvim/commit/8203e8c9e54e69e5330a3af8e48da328c271f4ce))
* **agents:** derive feature counts from source instead of hardcoding ([04ec9b0](https://github.com/wsdjeg/chat.nvim/commit/04ec9b0d603b62a2ed18d94507f48f4621a4c761))
* **agents:** forbid keystroke simulation in headless tests ([9b3b1c5](https://github.com/wsdjeg/chat.nvim/commit/9b3b1c542869109bcfa3ef595050841b799de944))
* **api:** complete the endpoint tables and the built-in skills list ([da586bd](https://github.com/wsdjeg/chat.nvim/commit/da586bdd481f20dc05eb0a376a370dfff4aca675))
* compress AGENTS.md prose without losing rules ([6500d6d](https://github.com/wsdjeg/chat.nvim/commit/6500d6d90fe288b88ff8db604f9493727ba8d35a))
* document truncation paging and unbridge argument forms ([bb609df](https://github.com/wsdjeg/chat.nvim/commit/bb609dfa61753d57689ba11791793252a5416e8e))
* **help:** add missing &lt;Leader&gt;fx keymap for Picker chat_trash ([fa8d274](https://github.com/wsdjeg/chat.nvim/commit/fa8d274f87c54c7a645f4ca45df8c3d7fa8114bc))
* **ideas:** add memory system capability gaps proposal ([bb0206b](https://github.com/wsdjeg/chat.nvim/commit/bb0206b2d216aca880b4705c8ad21bac2c28444c))
* **ideas:** drop 001 project-scoped tools as unsafe ([dfff00b](https://github.com/wsdjeg/chat.nvim/commit/dfff00b9a74f59efada00117b8e45119bc8426b4))
* **ideas:** drop fully shipped ideas, mark partial ones ([e750de7](https://github.com/wsdjeg/chat.nvim/commit/e750de72a8261d386e40ab34ef53736ef1f2dbed))
* **providers:** title every provider section with its display_name ([3323b4b](https://github.com/wsdjeg/chat.nvim/commit/3323b4bdb65d333ee3f77e2abde72bd0b5ec9d69))
* **readme:** condense the features list ([2d10bd0](https://github.com/wsdjeg/chat.nvim/commit/2d10bd0ec75115f2933e740c13be3f80bce765f8))
* **readme:** drop redundant provider/tool summary line ([c7b45c0](https://github.com/wsdjeg/chat.nvim/commit/c7b45c0fb08d5afe7c07c7430a4be122c73bb96a))
* replace hero screenshot asset in readme and homepage ([80e2aec](https://github.com/wsdjeg/chat.nvim/commit/80e2aec9e3a18b622a0f5744567c0ce302b376c2))
* reposition as an AI agent runtime in README and site homepage ([457c32a](https://github.com/wsdjeg/chat.nvim/commit/457c32a5254b86be523db21ad89b584f97c1e1fc))
* restructure AGENTS.md to match job.nvim layout ([f06769d](https://github.com/wsdjeg/chat.nvim/commit/f06769da2852de68e4df342c4525a2a7dfdfcbb0))
* **schedule_task:** state restart behavior accurately ([aecf3ac](https://github.com/wsdjeg/chat.nvim/commit/aecf3acf45cb50581f640220086911f2c158c594))
* sync chat.txt and http.md with code ([b7deda9](https://github.com/wsdjeg/chat.nvim/commit/b7deda930e777386d2a2bf352237d9718fdae4ce))
* sync provider count to 25 and forbid nested provider dirs ([6a7c91b](https://github.com/wsdjeg/chat.nvim/commit/6a7c91b54729bc8ee44017de3951c7da038e89ca))


### Tests

* add wall-clock profile mode and cache test deps ([e232aa5](https://github.com/wsdjeg/chat.nvim/commit/e232aa521bf6c8f9cc22bd13dcbf7efebeacc560))
* **lark:** scope the poll timer assertion to poll-created handles ([bac9932](https://github.com/wsdjeg/chat.nvim/commit/bac99320c13b443bc5156ceae1aab631bad2d21d))

## [1.12.0](https://github.com/wsdjeg/chat.nvim/compare/v1.11.1...v1.12.0) (2026-11-15)


### Features

* **bitable:** add field create/update/delete actions ([c225248](https://github.com/wsdjeg/chat.nvim/commit/c225248916b4c3d51208ba1e94cdfa4a22e196b8))
* **cache:** probe where the request prefix stops matching ([9fea496](https://github.com/wsdjeg/chat.nvim/commit/9fea4962adbac06c6aa1fd0d7a9e9a065f42bbdf))
* **context:** add slide_step for cache-stable truncation window ([6c477dc](https://github.com/wsdjeg/chat.nvim/commit/6c477dcba1dcf09e1457a21971bc06271c49fde6))
* **discord:** access control and in-chat /allow, /deny, /acl ([28a9971](https://github.com/wsdjeg/chat.nvim/commit/28a99714fbb23985cb3ef37c939f02f0f582be5e))
* **discord:** add private and group chat containers ([b44e15d](https://github.com/wsdjeg/chat.nvim/commit/b44e15d22b2530756772df95a6b16aea44839380))
* **http:** auto-select first available model when provider set without model ([7183e48](https://github.com/wsdjeg/chat.nvim/commit/7183e48699fd31782b9b88f37ee7d5918184c354))
* **http:** expose cached_tokens in session usage ([7e5c298](https://github.com/wsdjeg/chat.nvim/commit/7e5c2986ec41b252f6ce99fc3b89c4e408e363a8))
* **http:** expose usage statistics via GET/DELETE /usage-stats ([e4a2fff](https://github.com/wsdjeg/chat.nvim/commit/e4a2fffe8f026a3af854f216b345fbbadd665830))
* **http:** return JSON body on 401 and log request lifecycle ([fc18a7f](https://github.com/wsdjeg/chat.nvim/commit/fc18a7f4cd82280a204e607afbc4b2e71f71d390))
* **integrations:** paginate /list with global numbering ([08d8ee0](https://github.com/wsdjeg/chat.nvim/commit/08d8ee0a0defd84f6974225c4aee0d59ce73c4f0))
* **integrations:** register p2p workspaces into allowed_path ([6da4673](https://github.com/wsdjeg/chat.nvim/commit/6da467321f5386bce9f68315017ef3c2b5007e85))
* **integrations:** render /list as a markdown ordered list ([0da3347](https://github.com/wsdjeg/chat.nvim/commit/0da334799be9033a67cab6c5be406bd1a09e352c))
* **integrations:** send Lark messages as interactive card ([8e44036](https://github.com/wsdjeg/chat.nvim/commit/8e44036819668971e9be97797b13c9b16c537b92))
* **lark:** add ACL layer with in-chat /allow and /deny for admins ([9eaffe7](https://github.com/wsdjeg/chat.nvim/commit/9eaffe7341c4872c62af7e0629305f7bf8445855))
* **lark:** add lark_sheets and lark_docx tools with wiki link resolution ([728b843](https://github.com/wsdjeg/chat.nvim/commit/728b843f50bd38d323700632bd31ef8989de687a))
* **lark:** auto-provision p2p containers for allowed users ([4ac55ad](https://github.com/wsdjeg/chat.nvim/commit/4ac55adccdddd43c728706c13f8c2da3da3794e0))
* **lark:** container abstraction + private chat (P2P) support ([fe5c2cb](https://github.com/wsdjeg/chat.nvim/commit/fe5c2cbd8cb7909ac1afa3eaa64029f9827ba339))
* **lark:** isolate p2p session cwd per chat ([e2906f4](https://github.com/wsdjeg/chat.nvim/commit/e2906f4dfd29cb35e25e4ee222a8b9f5de822471))
* **lark:** resolve ACL email and mobile entries to open_id ([0fbc9fe](https://github.com/wsdjeg/chat.nvim/commit/0fbc9feb7cbfa59497a2f2e1b1a07d13761886c1))
* **telegram:** skip pending updates on startup ([ad29d10](https://github.com/wsdjeg/chat.nvim/commit/ad29d10494f062759d599e982b07789d99b1a1a2))
* **tools:** add bitable tool for Feishu/Lark Bitable records ([4b0f324](https://github.com/wsdjeg/chat.nvim/commit/4b0f324d5de930e4627eeb98762bce4532d296ea))
* **tools:** find_tool query accepts string array and fuzzy matching ([3f91fbe](https://github.com/wsdjeg/chat.nvim/commit/3f91fbe2caebbf45714873e608afa94ca87e650b))
* **ui:** render result window title as three badge pills ([55c0170](https://github.com/wsdjeg/chat.nvim/commit/55c0170d7d89fb4940af980b824d7f097f97449b))
* **usage:** add normalized token usage module ([4dce6fe](https://github.com/wsdjeg/chat.nvim/commit/4dce6fec4e3a031b38758e646a2e6d6ebe4741c8))
* **usage:** per provider/model request and token accounting ([aba7e70](https://github.com/wsdjeg/chat.nvim/commit/aba7e70cae0cb3b5c388f97c28f1da7a647c5e52))
* **windows:** render prompt title as three pills ([197bac1](https://github.com/wsdjeg/chat.nvim/commit/197bac114dfc3227455326e35ff056554b1681c4))
* **windows:** show cache hit ratio in result window title ([7ad508f](https://github.com/wsdjeg/chat.nvim/commit/7ad508f791acf0194b7d1887c5c36a9fad5b7bb0))
* **windows:** simplify prompt title and add input placeholder ([bead1a0](https://github.com/wsdjeg/chat.nvim/commit/bead1a01792b90759955edafa51b11352a617924))


### Bug Fixes

* **context:** move context notice to the tail so prefix cache survives ([4f402a8](https://github.com/wsdjeg/chat.nvim/commit/4f402a86bde94ca21f3d6cbce0f70311947bd139))
* **formatter:** show cache hit rate for every provider ([0f4549c](https://github.com/wsdjeg/chat.nvim/commit/0f4549c22359e4adb4aa232fe19a8c187d5d1356))
* **integrations:** re-register per-chat workspaces on every binding lookup ([7d09d0b](https://github.com/wsdjeg/chat.nvim/commit/7d09d0b2fcc299b6eb01725c18ad5d739a505a0c))
* **integrations:** retry lark bot identity so group mentions work ([4fb662f](https://github.com/wsdjeg/chat.nvim/commit/4fb662fad1868cc510e7bfdef5c52129cacc2662))
* **integrations:** route lark p2p replies back to the peer ([c9cae5d](https://github.com/wsdjeg/chat.nvim/commit/c9cae5da8c196f6c17e05710635ba61b337ebdab))
* **integrations:** stop passing session as weixin user_id in command replies ([b363d68](https://github.com/wsdjeg/chat.nvim/commit/b363d68c9b227be6a6e4e5a1a8739719465b0568))
* **integrations:** strip mention prefix in lark messages ([bd423dd](https://github.com/wsdjeg/chat.nvim/commit/bd423dd03d364024698f07b61167ca30573e6aea))
* **lark:** abort poll chain when disconnect interrupts a round ([47d51ed](https://github.com/wsdjeg/chat.nvim/commit/47d51ede3b586e312e464039ee3945324ffa2416))
* **lark:** close the poll timer handle on disconnect ([8a926d5](https://github.com/wsdjeg/chat.nvim/commit/8a926d5f2880055c4808df31a7ec1639a082ec00))
* **lark:** drop container bindings whose session no longer exists ([2da226f](https://github.com/wsdjeg/chat.nvim/commit/2da226fb6071a4c98a979aa6b7cca9db02bc92b7))
* **lark:** drop the whole batch when the tenant token is unavailable ([ec60546](https://github.com/wsdjeg/chat.nvim/commit/ec60546796954c87feacb39555c14cddf7c7482f))
* **lark:** keep the newest processed ids and bound the cache in memory ([c6361cb](https://github.com/wsdjeg/chat.nvim/commit/c6361cb1d04a5fb3b760ab981fecefc8838457bf))
* **lark:** render non-text messages as readable markers ([e195829](https://github.com/wsdjeg/chat.nvim/commit/e19582934820bc192627a80d55ad9833d5355e46))
* **lark:** reset message cursors to now on startup ([4906590](https://github.com/wsdjeg/chat.nvim/commit/4906590de0f756410e15d2ed04ac8e35c0eae675))
* **lark:** seed a cursor when a container is registered ([a60369f](https://github.com/wsdjeg/chat.nvim/commit/a60369fbc320a824db74f4677071796dd721c216))
* **lark:** serialize sends across the token resolution window ([4e38ab2](https://github.com/wsdjeg/chat.nvim/commit/4e38ab2afc006ad6a115749a26828b4caad9ba11))
* **lark:** settle create_p2p when a request fails to spawn ([db6ec98](https://github.com/wsdjeg/chat.nvim/commit/db6ec98d95b8111a60f1b6673c19fa6d3c24fcc0))
* **lark:** surface curl stderr when tenant token request fails ([b3fa258](https://github.com/wsdjeg/chat.nvim/commit/b3fa2585b56c0d8d32997e840b1bd799e2667246))
* **picker:** list per-chat bridged sessions in integrations source ([2236c9e](https://github.com/wsdjeg/chat.nvim/commit/2236c9ecc3a2d4e96411048b8c5e156ff36a3438))
* **picker:** show session title in integrations source ([a4c2bf0](https://github.com/wsdjeg/chat.nvim/commit/a4c2bf0642188ef849927218575ee9acd4808889))
* **preview:** render cached tokens for every provider ([4464b2c](https://github.com/wsdjeg/chat.nvim/commit/4464b2cbb7028e48f5d589cbc09fa2b65505f2f3))
* **protocol:** drop late stdout chunks after buffers are released ([871f04d](https://github.com/wsdjeg/chat.nvim/commit/871f04d69ac508af51f25055f21bd3b284176974))
* **protocol:** keep responses finished with unknown reasons in history ([dd0bcd1](https://github.com/wsdjeg/chat.nvim/commit/dd0bcd14aa9cd3db04c619c8fffdc4e6c56b10e2))
* **sessions:** push assistant replies to integrations again ([c862f09](https://github.com/wsdjeg/chat.nvim/commit/c862f09f032ae88fc5e56301cd05c7d3bec4da9e))
* **sessions:** stop resending reasoning_content in request messages ([e70b6bf](https://github.com/wsdjeg/chat.nvim/commit/e70b6bf45cd7eb6af60334e9d638f926fd659f1c))
* **sessions:** switch to previous session when deleting current one ([3e85540](https://github.com/wsdjeg/chat.nvim/commit/3e85540a5309a3af35455860f3806fda2dd250e5))
* **telegram:** verify p2p/group/ACL behaviour and fix dead peer check ([27658d7](https://github.com/wsdjeg/chat.nvim/commit/27658d7e8ee72450fb9bb24e6fcf4fe1ee732ed3))
* **test:** make log and move_file specs hardware independent ([369d08b](https://github.com/wsdjeg/chat.nvim/commit/369d08b210fee0a325888605503d5e546c98f621))
* **tools:** bypass proxy for loopback URLs in fetch_web ([6a8d1d9](https://github.com/wsdjeg/chat.nvim/commit/6a8d1d9464e7851986fcbd4ddee7fd36a091fd45))
* **tools:** detect failed deletions instead of reporting success ([8be6b59](https://github.com/wsdjeg/chat.nvim/commit/8be6b5964fa3123b6b88dc5f2da53c86389a6af2))
* **tools:** freeze lazy tool order per turn to preserve prefix cache ([bf392c2](https://github.com/wsdjeg/chat.nvim/commit/bf392c2eda61dcbd09d113d3ae3e682edacf07dd))
* **ui:** ignore empty prompt submissions ([dff12b3](https://github.com/wsdjeg/chat.nvim/commit/dff12b31de1813f026d053ac90d6faf269a54654))
* **ui:** keep spinner frame visible in result window title ([7da3bb2](https://github.com/wsdjeg/chat.nvim/commit/7da3bb2d39302cbedbfe931031776e9760119d07))
* **windows:** add missing separator between provider and model in prompt title ([d304b6e](https://github.com/wsdjeg/chat.nvim/commit/d304b6e0be56bfe5adc481d715dca1242f8d4200))
* **windows:** restore prompt title badges and blend placeholder with CursorLine ([b7f3d70](https://github.com/wsdjeg/chat.nvim/commit/b7f3d70ce4cfdcfa08b600afd518fdc61e567acf))


### Code Refactoring

* **bridge:** unify bridge return contract and surface it in :Chat ([beb8149](https://github.com/wsdjeg/chat.nvim/commit/beb814948319483e80eaa1260c2ef9980a7dc644))
* **cache:** reuse chat.usage for cached token extraction ([20bd858](https://github.com/wsdjeg/chat.nvim/commit/20bd8581210a4836e1311c19e447bb5bbea96eb4))
* **integrations:** move lark helpers into integrations/lark/ ([4b31445](https://github.com/wsdjeg/chat.nvim/commit/4b314457b996b4d1308e70e352944e7add7ed46b))
* **integrations:** route all bridge queries through chat.bridge ([7cb61ce](https://github.com/wsdjeg/chat.nvim/commit/7cb61cee980e5e1a79a027f6fd717cec9ef752d8))
* **integrations:** split lark.lua into submodules ([25330f5](https://github.com/wsdjeg/chat.nvim/commit/25330f572f35c8873bb2f95bd3f434987ca36d30))
* **lark:** use chunker.Limits.LARK for message limit ([ce418b3](https://github.com/wsdjeg/chat.nvim/commit/ce418b3c759d5df546c6a1cc1353b08995d5e220)), closes [#12](https://github.com/wsdjeg/chat.nvim/issues/12)
* **sessions:** accumulate token usage through chat.usage ([1ae048f](https://github.com/wsdjeg/chat.nvim/commit/1ae048f8dc561f03568125f84fca824a772063a1))
* **telegram:** split integration into modules with acl and p2p ([71064de](https://github.com/wsdjeg/chat.nvim/commit/71064def5ac59862d5298714cecb42332ad78cc9))
* **tools:** return terse confirmations from find_tool ([dbe563c](https://github.com/wsdjeg/chat.nvim/commit/dbe563cbc80fb610a87b34a02c38475435cb9996))


### Performance Improvements

* **context:** move the volatile window notice to the tail ([3d44a5c](https://github.com/wsdjeg/chat.nvim/commit/3d44a5c4ba31b1612ea2cb3436a795ac3cccceac))
* **tools:** keep request tools array ordered append-only ([26385d2](https://github.com/wsdjeg/chat.nvim/commit/26385d27959e4a9196ce983c4c4f3cbb2ea5831c))


### Documentation

* add Lark ACL and bindings design proposal ([e382384](https://github.com/wsdjeg/chat.nvim/commit/e38238419a19bcb1f450d2a5cdae5f4e78a98fe6))
* **bitable:** document that app_token cannot be discovered ([54ac62f](https://github.com/wsdjeg/chat.nvim/commit/54ac62feec110e77ce06832180909c57c487bab0))
* **bridge:** document the unified bridge semantics ([767e677](https://github.com/wsdjeg/chat.nvim/commit/767e6772b9bb8cc61d94a0696ee366c85533cb81))
* **configuration:** document where usage and cache numbers show up ([d6729ed](https://github.com/wsdjeg/chat.nvim/commit/d6729ed64ffa21a22679724e41add69dc968c0fc))
* correct built-in tool count from 47 to 49 ([60a1527](https://github.com/wsdjeg/chat.nvim/commit/60a15274a43c0ac35c0e211ef3c587992cf5b30f))
* document cached_tokens in session file format and usage display ([6440c53](https://github.com/wsdjeg/chat.nvim/commit/6440c53d0aaba0f2465751cacce30b0ae8ee4368))
* document headless start(), bundled skills, and update counts ([b480d3d](https://github.com/wsdjeg/chat.nvim/commit/b480d3df67a7ef4a931a0257ef8e4e48010fd9d1))
* **ideas:** add lark binding entry design for platform-level bridge command ([ed7776d](https://github.com/wsdjeg/chat.nvim/commit/ed7776d50fda1b19397b77825f5cc7f0b0f217e6))
* **ideas:** support email/phone/open_id in lark ACL config ([45500bc](https://github.com/wsdjeg/chat.nvim/commit/45500bc75bee7820688cc48f9043516ab0ae06c2))
* **integrations:** correct workspace registration semantics ([9a7aa88](https://github.com/wsdjeg/chat.nvim/commit/9a7aa88410020ea508e1124f53c6d6fc4acfe73d))
* **integrations:** deduplicate and reorganize lark guide ([f1769da](https://github.com/wsdjeg/chat.nvim/commit/f1769da84397bed6df929000a5cac5d6a1bf28fb))
* **integrations:** rewrite lark setup with app creation, scopes and troubleshooting ([d1c0a2c](https://github.com/wsdjeg/chat.nvim/commit/d1c0a2c9c50cb300d5f5113c12e02d805de9c467))
* **lark:** document ACL persistence and revocation ([5afc2e0](https://github.com/wsdjeg/chat.nvim/commit/5afc2e0f2e4fd3687ed5181fd6c34f0239b51096))
* **lark:** document p2p per-chat workspaces ([76674cc](https://github.com/wsdjeg/chat.nvim/commit/76674cc081bce6675985d86818cf0ff6898b1037))
* **lark:** note replies are sent as interactive markdown cards ([4065056](https://github.com/wsdjeg/chat.nvim/commit/4065056de3fc2f0dfdb363d9f29da9c79b72e72e))
* **readme:** restructure for faster onboarding ([75e7f82](https://github.com/wsdjeg/chat.nvim/commit/75e7f82f8c4ca8535d65e37c918bbbfb5fdf4550))
* remove stray code fence breaking Basic Usage heading ([a2a3900](https://github.com/wsdjeg/chat.nvim/commit/a2a3900e5e9315958a9702d274540e05985198ed))
* sync tool/provider counts and add /toggle-force-push skill ([c0bdac5](https://github.com/wsdjeg/chat.nvim/commit/c0bdac5b3bbee52a24295b4900115841bc2ece36))
* **telegram:** complete access control and troubleshooting sections ([8462d8b](https://github.com/wsdjeg/chat.nvim/commit/8462d8b04499eebe2f6846682ab5b5b0d27b53e1))
* **telegram:** document acl, p2p policy and per-chat sessions ([a4316dd](https://github.com/wsdjeg/chat.nvim/commit/a4316dd464b4c9ccd77134cf592482182e0a0ad8))
* **usage:** fix session title display location ([00f4987](https://github.com/wsdjeg/chat.nvim/commit/00f4987ae6be9ecce99c910463f0f7493f25d5d9))


### Tests

* **integrations:** guard send_message routing hint for every platform ([74b9543](https://github.com/wsdjeg/chat.nvim/commit/74b9543d0b53d17a920db712d3ac4bde6d8c2124))
* keep p2p workspaces out of the repository root ([de28646](https://github.com/wsdjeg/chat.nvim/commit/de28646fd07a24c479a9ef99f5da5c4807eb6f06))
* **lark:** assert interactive card payload in send specs ([65ccb68](https://github.com/wsdjeg/chat.nvim/commit/65ccb68fccd6a1e2af5f8d6850690fd4f5c576b6))
* **lark:** disconnect pollers in TestLarkAclEmail tearDown ([887fe7e](https://github.com/wsdjeg/chat.nvim/commit/887fe7e6e0275780f640a4d4b9f4084fe3ea5347))
* switch test runner output to tap ([4aa6c7a](https://github.com/wsdjeg/chat.nvim/commit/4aa6c7af9dc394c678a32d4c9b9a25128d97f8c1))
* **usage:** cover provider cache shapes in UI and session totals ([21b2fd0](https://github.com/wsdjeg/chat.nvim/commit/21b2fd021a454a043b06ea963f9b61a9564c4271))
* **weixin:** add end-to-end coverage for inbound to reply flow ([dce82f7](https://github.com/wsdjeg/chat.nvim/commit/dce82f71f5b29bd38d3a0f93deeb489a158386a6))

## [1.11.1](https://github.com/wsdjeg/chat.nvim/compare/v1.11.0...v1.11.1) (2026-10-25)


### Tests

* **ffmpeg:** stub ffmpeg availability in job-callback tests ([fd3e185](https://github.com/wsdjeg/chat.nvim/commit/fd3e185b8f32c08eb3074f9a006bf02cb9287bee))

## [1.11.0](https://github.com/wsdjeg/chat.nvim/compare/v1.10.0...v1.11.0) (2026-10-24)


### Features

* add read-only mastodon tool (fetch/search/timeline) ([387f244](https://github.com/wsdjeg/chat.nvim/commit/387f244741c9a84b6ee3ed89441d486494c17384))
* **file_info:** show octal mode alongside symbolic permissions ([ff940ad](https://github.com/wsdjeg/chat.nvim/commit/ff940ad4b5986c96db569316aa0879caa023323e))
* **http:** add session message search via GET /messages?q= ([a64bc53](https://github.com/wsdjeg/chat.nvim/commit/a64bc53a7fb4b285c38babb531ee30e05ffb5df8))
* include real delta content in protocol debug logs ([03f00e3](https://github.com/wsdjeg/chat.nvim/commit/03f00e364dbac09120f03174e231d4f544e652dd))
* **providers:** support multiple api keys per provider ([7b2eda3](https://github.com/wsdjeg/chat.nvim/commit/7b2eda3d20e1cdde490c47a2d112b0f2d339bbab))
* **providers:** update volcengine coding plan model list ([9068da2](https://github.com/wsdjeg/chat.nvim/commit/9068da2d7884424c32adb22d290ef5c37ad7ddf7))
* **sessions:** auto-continue responses truncated by max_tokens ([f211a37](https://github.com/wsdjeg/chat.nvim/commit/f211a37fbf01a9f244c0e97c218a855e304cb9b3))
* **sessions:** log auto-continue requests at warn level ([1b76809](https://github.com/wsdjeg/chat.nvim/commit/1b768096ea37af11713fa6266d893a82ee88da10))
* **tokens:** add transparent api-key failover and quota cooldown ([439c131](https://github.com/wsdjeg/chat.nvim/commit/439c13127ea072d30fcda038f61eec293a906c16))
* **tools:** add chmod action to write_file tool ([cb956dd](https://github.com/wsdjeg/chat.nvim/commit/cb956dd94bde6ea8019c3df4898153bebc120eba))
* **tools:** add markdown param to fetch_web ([44691a9](https://github.com/wsdjeg/chat.nvim/commit/44691a9624650a212a0b4dfa05c96845648160bb))
* **tools:** add send_email tool via system mail command ([a2aa11e](https://github.com/wsdjeg/chat.nvim/commit/a2aa11edfa3a3c2b8d8f73119004e6701768939e))
* **tools:** show api-key rotation notice in the chat window ([62067aa](https://github.com/wsdjeg/chat.nvim/commit/62067aa8e7f75754d3e4faf57a4cce7ef5fd9704))
* **ui:** add names config for role display names ([8bae9bf](https://github.com/wsdjeg/chat.nvim/commit/8bae9bfcc29d9347d8bad947601ce5025b7e8d58))
* **ui:** use custom names in HTML preview role badges ([06e37fb](https://github.com/wsdjeg/chat.nvim/commit/06e37fb4bb9f4448384ba567ec45d56c3a6cfb77))
* **user:** auto-detect system username when id is empty ([e9ba2d9](https://github.com/wsdjeg/chat.nvim/commit/e9ba2d9256e057096d41dfa018701f1ee0f811a5))
* **volcengine:** update coding plan model list ([e120bb0](https://github.com/wsdjeg/chat.nvim/commit/e120bb0d2f2cef883654198c94d300a787ef22b5))
* **weixin:** retry failed message sends once before logging error ([f29b1ac](https://github.com/wsdjeg/chat.nvim/commit/f29b1acaed11636fe9849843f7d7c7fa0f5f4e7b))


### Bug Fixes

* address code review findings ([025e709](https://github.com/wsdjeg/chat.nvim/commit/025e7094e87379a0551a01e3d4ca8cc1b1640b12))
* **context:** append context notice at message list end ([eac6d50](https://github.com/wsdjeg/chat.nvim/commit/eac6d500a370d0532a1ea3dbf2bd4a73ea5d150e))
* display error message when switch api key ([af839bb](https://github.com/wsdjeg/chat.nvim/commit/af839bb3649f1010541a5cb696fe9002ff9d46a0))
* **docs:** add bigdecimal gem for Ruby 3.4 compatibility ([f3818e3](https://github.com/wsdjeg/chat.nvim/commit/f3818e37931b34ade0c2c9cc27ba42b17b262f1a))
* **docs:** add csv gem for Ruby 3.4 compatibility ([d4a056e](https://github.com/wsdjeg/chat.nvim/commit/d4a056e8298cccbd731935e56d90123512339c5d))
* **docs:** patch liquid taint_check from Gemfile for ruby 3.2+ ([84b1c10](https://github.com/wsdjeg/chat.nvim/commit/84b1c1059e2c57d0bf1f5af3519f3d752dd8e8ac))
* **docs:** replace github-pages gem with modern Jekyll 4.4 stack ([07ffa18](https://github.com/wsdjeg/chat.nvim/commit/07ffa181e736c5e29c4c03eb941df2d94203bb93))
* **docs:** stub liquid taint_check for ruby 3.2+ ([dec7f42](https://github.com/wsdjeg/chat.nvim/commit/dec7f4250ceff03e702305f80e1c77de915afa14))
* **http:** use UTF-8 safe truncation for session title and message preview ([e95cff8](https://github.com/wsdjeg/chat.nvim/commit/e95cff8ab65fa45b54877c58a311e6258e787e54))
* **memory:** fall back to direct write when atomic rename fails ([094d633](https://github.com/wsdjeg/chat.nvim/commit/094d6336f67973e954ebc4624e51a692537c1aff))
* **protocol:** decide key rotation before report_error drops job binding ([add26fc](https://github.com/wsdjeg/chat.nvim/commit/add26fceff724892b0ea8742713b2b042511e541))
* **protocol:** guard auto-continue and request edge cases ([fe6b198](https://github.com/wsdjeg/chat.nvim/commit/fe6b1989a759abba7fb7e2dc5603dd84e95e385d))
* **protocol:** persist error messages to session cache ([0f3ded5](https://github.com/wsdjeg/chat.nvim/commit/0f3ded52822f9de099a4c6f9fcf3ffe25fd3fa4d))
* **sessions:** guard on_progress_exit against nil session ([9bd7f9d](https://github.com/wsdjeg/chat.nvim/commit/9bd7f9d73e70b5dfdf6151cca474be76d4125dcf))
* **sessions:** include reasoning length in auto-continue log ([e5658fe](https://github.com/wsdjeg/chat.nvim/commit/e5658fe9f0c510338eff3b165292bb2979f94aa4))
* **sessions:** log argument decode failures at warn level ([9a46893](https://github.com/wsdjeg/chat.nvim/commit/9a468938881348643dbda4c6bbc88bdcd754cad8))
* **sessions:** preserve notice field in HTTP GET /messages ([2e75340](https://github.com/wsdjeg/chat.nvim/commit/2e753405433b971c381d6004902b5678213a86c1))
* **sessions:** release deadlocked sessions when tool callbacks crash ([000aadb](https://github.com/wsdjeg/chat.nvim/commit/000aadb0044ba4cca9988069451e9578ca2ee9f6))
* **test:** align failover regression test with error-display behavior ([bd8fa97](https://github.com/wsdjeg/chat.nvim/commit/bd8fa970b2fb4be3b3bba9a10764841a91f53e73))
* **tools:** align git_add scheme with implementation via anyOf ([00a28d3](https://github.com/wsdjeg/chat.nvim/commit/00a28d3d631c7e2cd9c7e3af8c7436324f4fd4f5))
* **tools:** coerce numeric string params in fetch_web to prevent on_exit crash ([d197a6e](https://github.com/wsdjeg/chat.nvim/commit/d197a6ec37116b5ac65d88658cf77b29dc1e46ec))
* **tools:** fail fast when job.start cannot spawn the process ([b105fca](https://github.com/wsdjeg/chat.nvim/commit/b105fcacbfd710d5f03c2fa4612fe3c21ec04169))
* **tools:** normalize tool arguments against scheme at entry point ([6a17f75](https://github.com/wsdjeg/chat.nvim/commit/6a17f75ab1b6922b972f01a4738f35aea0f2d9dc))
* **tools:** report error when write_file remove fails ([f97f43a](https://github.com/wsdjeg/chat.nvim/commit/f97f43a610c906281b24dc26eb0b328a7ec0f371))
* **tools:** tolerate bare values when decoding tool call arguments ([556a969](https://github.com/wsdjeg/chat.nvim/commit/556a96993dc5cedc98cfd8791ab75ea79c18c7c4))


### Code Refactoring

* **http:** decouple message search into dedicated endpoint ([20b1cf8](https://github.com/wsdjeg/chat.nvim/commit/20b1cf8fc9b07b4a8598421d8dd25f34c7aad2f0))
* **log:** correct log levels across modules to match semantics ([ab576d3](https://github.com/wsdjeg/chat.nvim/commit/ab576d3433f6cf30d3336a2ff97d9635e8d8979b))
* **providers:** drop deprecated glm-5.2, glm-latest, minimax-m2.7, kimi-k2.6 models ([812ee43](https://github.com/wsdjeg/chat.nvim/commit/812ee4327cf7efc7a182bb8b57de9e5269b3e0fa))


### Documentation

* add ideas/ pool with project-scoped tools proposal ([abc6204](https://github.com/wsdjeg/chat.nvim/commit/abc62049b55fb8f005c837aadd916d4750604b45))
* add MCP 2.0 stateless client design idea ([1ffca6d](https://github.com/wsdjeg/chat.nvim/commit/1ffca6d08a20638192e5504b5388d45bd1dcb486))
* **agents:** make commit body mandatory ([82fd045](https://github.com/wsdjeg/chat.nvim/commit/82fd04551c8beb5d78286bc3bf6196b69696dafa))
* **agents:** require set_prompt after modifying agent prompt file ([d2dfd2f](https://github.com/wsdjeg/chat.nvim/commit/d2dfd2fb3d125738da7ae47ab58ed45ce47bedef))
* audit README against current code ([b616930](https://github.com/wsdjeg/chat.nvim/commit/b616930cda7feb34fa178b1737aab05f541e9fba))
* **http:** add message search examples to clients ([2bea903](https://github.com/wsdjeg/chat.nvim/commit/2bea903b641e57d0cde4146f433109ef30743365))
* **ideas:** add finish_reason handling idea ([1578e95](https://github.com/wsdjeg/chat.nvim/commit/1578e9523630f41430d2fa449eb20bcd08e76493))
* **ideas:** add multi-token support idea draft ([44b851a](https://github.com/wsdjeg/chat.nvim/commit/44b851a5676e46c106b75d2264f37f0e5333d2e9))
* sync provider and multi-key documentation with code ([1fb7a29](https://github.com/wsdjeg/chat.nvim/commit/1fb7a2949a1dca86a0f75e2722c4ba1915ac7bc0))
* **tokens:** document multi-key api rotation and cooldown options ([e961776](https://github.com/wsdjeg/chat.nvim/commit/e961776de7db1b9db9c6e89fbb4c715b21fb8a8e))
* **util:** add doc comment to iso_to_snowflake ([87e578a](https://github.com/wsdjeg/chat.nvim/commit/87e578a6524f86c46d2594c9dd619901246334eb))


### Tests

* add coverage for tools, sessions, memory, and protocol modules ([0ebfde4](https://github.com/wsdjeg/chat.nvim/commit/0ebfde4d6e33833f629322ecf23c5ffcab36a9d5))
* add coverage for windows UI, MCP transports, HTTP server, integrations ([7442ac5](https://github.com/wsdjeg/chat.nvim/commit/7442ac569ec91e3f92bf5c6f457f223d575af0cd))
* **context:** cover auto-continue trailing-assistant invariant ([82d348b](https://github.com/wsdjeg/chat.nvim/commit/82d348b061c6b76de67897bfedc283b14238f332))
* cover scheduler timer firing and skills builtin handlers ([e1cec12](https://github.com/wsdjeg/chat.nvim/commit/e1cec12ae52b0919b68a607a769834fb952d1407))
* **ffmpeg:** clean up test temp dir left by async jobs ([0af997c](https://github.com/wsdjeg/chat.nvim/commit/0af997ca062eb1f9dc2f1596371a7052945eabec))
* raise coverage from 85% to 89%, lift 17 files above 80% ([7001c1e](https://github.com/wsdjeg/chat.nvim/commit/7001c1e2775ccda3fc74adf793f4a9e1c764258a))
* raise coverage from 89% to 91%, every file now above 80% ([01ed28b](https://github.com/wsdjeg/chat.nvim/commit/01ed28b4260769ec0e70172bb0c259c270253934))
* **tools:** disable GPG signing in temp git repos to fix Windows hang ([85c76b7](https://github.com/wsdjeg/chat.nvim/commit/85c76b7c9f2b5f6b18b3a89d7a96922b84279ac0))

## [1.10.0](https://github.com/wsdjeg/chat.nvim/compare/v1.9.0...v1.10.0) (2026-09-11)


### Features

* add /disable-force-push skill to block force push per session ([49cebfe](https://github.com/wsdjeg/chat.nvim/commit/49cebfe82bbc9dc48c13ceea12e5ca4563d7b32a))
* add Markdown-aware message chunker for all integrations ([cb6ac94](https://github.com/wsdjeg/chat.nvim/commit/cb6ac94d940b69533be681d0774ae0c5bb46ba9c))
* **api:** add /skills endpoint to HTTP API ([1378176](https://github.com/wsdjeg/chat.nvim/commit/1378176a1961b3eb60dfd9a13b06a29c2038935a))
* auto-nudge AI when workspace is dirty after content-only response ([a8ba23c](https://github.com/wsdjeg/chat.nvim/commit/a8ba23c31e496519352166422771b3180533ade3))
* **http:** add GET/DELETE /logs endpoints for runtime log access ([033acca](https://github.com/wsdjeg/chat.nvim/commit/033acca79419869b8193a3900ecbef3741fd2f5a))
* **http:** add session token usage to /sessions endpoints ([c026794](https://github.com/wsdjeg/chat.nvim/commit/c0267942a516de75a1dcc47a14189a071510a9a3))
* **integrations:** show available integrations in /list when none installed ([b55b0c0](https://github.com/wsdjeg/chat.nvim/commit/b55b0c0de9174ea555f5d6ba777758c78ba4d247))
* **skills:** add /messages skill to capture Neovim errors for LLM fixing ([ebbd693](https://github.com/wsdjeg/chat.nvim/commit/ebbd6935c50a1177ff36fec4e539e7be64814fa1))
* **tools:** add find_tool tool discovery with lazy tool loading ([dd80622](https://github.com/wsdjeg/chat.nvim/commit/dd806220ac9b04fbe886503f78f49c5eada0267f))
* **tools:** add validate_scheme for tool scheme format validation ([e07c736](https://github.com/wsdjeg/chat.nvim/commit/e07c736399965c552916f9cc11b38fedab1f7a61))
* **tools:** clear activated lazy tools when turn ends with no tool calls ([3c96b0e](https://github.com/wsdjeg/chat.nvim/commit/3c96b0ea216d8195b88df9cc8ce864759dc29ed4))
* **tools:** support fileformat line endings in write_file ([8233be9](https://github.com/wsdjeg/chat.nvim/commit/8233be91bde4b0f517c381f7907ae2d7a9cfcf48))


### Bug Fixes

* **discord:** stop GET requests hanging on stdin forever ([988e3c0](https://github.com/wsdjeg/chat.nvim/commit/988e3c01b84140aca973d55d1969b6e197376db2))
* **http:** return error body on invalid JSON request body ([68145dc](https://github.com/wsdjeg/chat.nvim/commit/68145dcfac797bddbf806b1091a7666c6caa14b7))
* **integrations:** edge-triggered logging for discord/slack polling ([012686c](https://github.com/wsdjeg/chat.nvim/commit/012686cce4974cf2dc58572cc91b29a46169ea24))
* **integrations:** pass queued chunk in lark/slack send, guard fetch timers ([539f74f](https://github.com/wsdjeg/chat.nvim/commit/539f74fd54da9f742f0095774a939bd2e0741cb1))
* **integrations:** pass queued chunk to send functions in wecom/dingtalk/telegram ([41d3951](https://github.com/wsdjeg/chat.nvim/commit/41d3951b5a3c7beb2dbca07997cf9d421de6c336))
* **providers:** guard available_models callbacks against unexpected JSON ([80e3a86](https://github.com/wsdjeg/chat.nvim/commit/80e3a86486d9970ccd7de6234dd7725b8b662138))
* **providers:** sanitize request body as last defense against NonUTF8Body ([0515532](https://github.com/wsdjeg/chat.nvim/commit/051553236771c6abd6d843bd1ff4866058588207))
* **sessions:** sanitize non-UTF-8 message content before requests ([55b738a](https://github.com/wsdjeg/chat.nvim/commit/55b738a2a12b655bb105a7603278e31b071eda37))
* skip nudge_if_dirty when async tools are still pending ([760c767](https://github.com/wsdjeg/chat.nvim/commit/760c767442a33762035d2eee9bd050cd3ae4b1db))
* **test:** make job mock passthrough by default, opt-in interception ([b5ad970](https://github.com/wsdjeg/chat.nvim/commit/b5ad970d5cb2ce1bd580eb73097eea4cefb6a249))
* **tools:** cut tool introductions at UTF-8 boundary in find_tool catalog ([3094494](https://github.com/wsdjeg/chat.nvim/commit/309449480bfe4e357cc7c1076c2689fb6d5bd3cd))
* **tools:** sanitize MCP tool schemes to valid UTF-8 before request ([ada483a](https://github.com/wsdjeg/chat.nvim/commit/ada483a124153928b95a03ee57c7b9924c85a7aa))
* **weixin:** fix send_jobid nil crash causing last message not sent to WeChat ([eee7852](https://github.com/wsdjeg/chat.nvim/commit/eee7852f7e02cfd391881ffba636fd9d31642fd7))
* **weixin:** return jobid from send_message, isolate test config state ([909720f](https://github.com/wsdjeg/chat.nvim/commit/909720fee69238daa091109b8b47305b720c0e5b))


### Code Refactoring

* rename /disable-force-push to /toggle-force-push ([7a0c423](https://github.com/wsdjeg/chat.nvim/commit/7a0c42377e60f9e6dfc9e6f80ed6cff457ae03b0))
* **skills:** rename /messages to /nvim-messages ([a721e8d](https://github.com/wsdjeg/chat.nvim/commit/a721e8db939ba399d8130cbb6c45f81012265486))


### Documentation

* **agents:** add post-push workspace verification step to workflow ([ea7daee](https://github.com/wsdjeg/chat.nvim/commit/ea7daee481a77291ac7f50db88cf755fa65f8451))
* document find_tool and lazy tool loading ([9eb8881](https://github.com/wsdjeg/chat.nvim/commit/9eb8881bbad41434529338b511bcfe3c7fe6058d))
* fix skills documentation - add /delete and ChatSkillResult return type ([ad74ee7](https://github.com/wsdjeg/chat.nvim/commit/ad74ee7f3ef69ba5e77bb2859c485a377a11c396))


### Tests

* add make coverage target with luacov line coverage ([d6a84e1](https://github.com/wsdjeg/chat.nvim/commit/d6a84e156aaeca16b8bd8b9b2719e5e726722268))
* commit job mock and protocol stream spec, ignore junit output ([6f9af83](https://github.com/wsdjeg/chat.nvim/commit/6f9af8377818b8335a5d62315e3513508f26fe96))
* fix providers_spec assertions and add junit output for readable failures ([bfe2bb2](https://github.com/wsdjeg/chat.nvim/commit/bfe2bb238e769402fe3e1ecc9a987c08e656e2b3))
* fix ui_logic_spec assertions to match formatter/context/queue semantics ([a39b68e](https://github.com/wsdjeg/chat.nvim/commit/a39b68ebd6cf80c79c2c25b1d0c05f4ccf4c5b2b))
* **http:** add dispatcher-level tests for /skills endpoint ([32adf01](https://github.com/wsdjeg/chat.nvim/commit/32adf012fcb23cb7b90f03d2041d251575508c91))
* **http:** cover session usage in /session/new and per-session isolation ([c6e559c](https://github.com/wsdjeg/chat.nvim/commit/c6e559cc69c44d131981114798df6cdbc5d66e6d))
* **http:** encode path bodies with vim.json.encode for Windows ([53b8b5a](https://github.com/wsdjeg/chat.nvim/commit/53b8b5a7de582b13daad624da903edc8645211dc))

## [1.9.0](https://github.com/wsdjeg/chat.nvim/compare/v1.8.0...v1.9.0) (2026-08-08)


### Features

* add skill system for slash commands in prompt window ([660eda0](https://github.com/wsdjeg/chat.nvim/commit/660eda0521ad224d597f94ece35ce8535b678d70))
* delete message at cursor in result window via dd ([3a63a18](https://github.com/wsdjeg/chat.nvim/commit/3a63a181a1f404585c66648e8ac0ed3edf9ce282))
* **fetch_web:** add max_length parameter for truncation control ([da764de](https://github.com/wsdjeg/chat.nvim/commit/da764deca2c30f51850cf75a0ab95532db91b3e3))
* **git_fetch:** add --unshallow flag support ([1497736](https://github.com/wsdjeg/chat.nvim/commit/14977361f25fe222872673f4d872444446382aeb))
* **http:** add bridge/unbridge endpoints for session integrations ([a26f9ef](https://github.com/wsdjeg/chat.nvim/commit/a26f9ef97d03fbd7a0215042f6154f8e0e5bb4d8))
* **http:** add DELETE /session/{id}/messages/{index} endpoint ([50cb53a](https://github.com/wsdjeg/chat.nvim/commit/50cb53ab635f1b2ed4907ce9f7d0e8ea00c4a4a5))
* **http:** add GET/PUT /session/:id/upload-dir API ([1fb6365](https://github.com/wsdjeg/chat.nvim/commit/1fb63654b10b1a77ae5dcf84c48044eb9b3bd3ba))
* **http:** add POST /session/:id/upload endpoint for file uploads ([a1d300d](https://github.com/wsdjeg/chat.nvim/commit/a1d300dbdfcb49696dfbf8804563b47c63ae169d))
* **im:** sort /list sessions by pin first then last message time ([22a5ad1](https://github.com/wsdjeg/chat.nvim/commit/22a5ad1019cc93cfc41254ee9501240989448a35))
* **integration:** show title/provider/model in /session bind message ([d08f244](https://github.com/wsdjeg/chat.nvim/commit/d08f244fbd5de0b1bc73b7f842324d5394c10aa5))
* **integrations:** show session title in /list command ([0e7c15e](https://github.com/wsdjeg/chat.nvim/commit/0e7c15efcf477db87ddc314cb80d6514fa232b6e))
* **memory:** add dedup+update mechanism with hit_count tracking ([9bbc275](https://github.com/wsdjeg/chat.nvim/commit/9bbc2758d63c1ca57621db82dbdf1c60c440bc8b))
* **memory:** add hourly cleanup timer for daily memories ([60494fe](https://github.com/wsdjeg/chat.nvim/commit/60494fe6ab57a5c5561dc5e104fddb7b8de99747))
* **plan:** add step operations, plan lifecycle, and fix security issues ([a013a73](https://github.com/wsdjeg/chat.nvim/commit/a013a733af2c3bdd46ede90e8ae4e150f8e368a3))
* **plan:** session-isolated list with optional include_project ([2f83bb4](https://github.com/wsdjeg/chat.nvim/commit/2f83bb43886ba02aa0f29c8fa47d9488a7661425))
* **security:** block all tool access to .git directories ([9e2df5e](https://github.com/wsdjeg/chat.nvim/commit/9e2df5ed4fdc3b1472b680c0b3120dc1b753ff27))
* **skill:** add badge update step to setup-nvim-plugin-test skill ([0c34fd3](https://github.com/wsdjeg/chat.nvim/commit/0c34fd347d48c1e1ab39dfbcbdb3f84a44212bb2))
* **skill:** add version verification step to setup-nvim-plugin-test ([7f70a9b](https://github.com/wsdjeg/chat.nvim/commit/7f70a9bec8546487bcc6e98e23f45a724ce0bbd2))
* **skills:** add .gitignore update step for test/.deps in setup-nvim-plugin-test ([92e156a](https://github.com/wsdjeg/chat.nvim/commit/92e156a1b0fcd5ac476d8a269a3baffde4e49b6f))
* **skills:** add /setup-nvim-plugin-test skill ([453344a](https://github.com/wsdjeg/chat.nvim/commit/453344a42b784a16fe42d3df4ae85f5d9eec7b08))
* **skills:** add luarocks, release-please, AGENTS.md to setup-nvim-plugin-test ([f6d532d](https://github.com/wsdjeg/chat.nvim/commit/f6d532dc4798e7b845b62aa25ee51b73665f13cf))
* **skills:** add setup-nvim-plugin-test skill ([1688b73](https://github.com/wsdjeg/chat.nvim/commit/1688b730a3e16b0c57e3446fa06341132af74cf2))
* **skills:** add test.yml GitHub Actions reference to setup-nvim-plugin-test ([3dc83b3](https://github.com/wsdjeg/chat.nvim/commit/3dc83b3238bb8a5231cd6a6a5910a435970f0e93))
* **skills:** auto-load user skills from lua/chat/skills/*.lua ([78d5c17](https://github.com/wsdjeg/chat.nvim/commit/78d5c170851eac9a159b3fd6d373e40fb04abd4e))
* **skills:** intercept skill commands from HTTP/integration messages ([ced473b](https://github.com/wsdjeg/chat.nvim/commit/ced473bd1b2c031b20e05982a9933e7d5cccea5a))
* **skills:** return output text from skill handlers for HTTP feedback ([78a3cff](https://github.com/wsdjeg/chat.nvim/commit/78a3cfff219b42c2739c3b6ffbfd4e8c350b7de2))
* **skills:** support table return for handler with role and request control ([850f116](https://github.com/wsdjeg/chat.nvim/commit/850f116a1bb0c8c7d06d1e7c0dd0f1047a12c5aa))
* **skill:** verify existing files against requirements before skipping ([9c53c1d](https://github.com/wsdjeg/chat.nvim/commit/9c53c1de435ca34792afc0bd16e56239d0d173db))
* **tools:** add delete_directory tool with security checks ([629d081](https://github.com/wsdjeg/chat.nvim/commit/629d081f7a81999039c0ee03cbd56725837a7851))
* **tools:** add ffmpeg tool for image to webp conversion ([f0556ea](https://github.com/wsdjeg/chat.nvim/commit/f0556ead132458846e19b9dee516b65df9a91c25))
* **tools:** add git_rebase tool ([6588b9b](https://github.com/wsdjeg/chat.nvim/commit/6588b9b8577a1f11ba051a07e443cf7a3a8a5411))
* track cleared_at timestamp when session is cleared ([968872a](https://github.com/wsdjeg/chat.nvim/commit/968872a9a181d49074ad70e84d464250deda8e81))
* **weixin:** add DELETE /weixin/credentials endpoint for logout ([e010320](https://github.com/wsdjeg/chat.nvim/commit/e010320308cdb1c3562e8f18f1a7eecdef7f3127))
* **weixin:** add HTTP API for QR code login and credential caching ([6f6537b](https://github.com/wsdjeg/chat.nvim/commit/6f6537bd1ecacd346847482924eafdf648270b2a))
* **weixin:** add start_login_flow and GET /weixin/login/status endpoint ([0b1925f](https://github.com/wsdjeg/chat.nvim/commit/0b1925f481e6bcc1c356b362622e3e55b6864474))
* **weixin:** return connected status when credentials are valid ([f04ac99](https://github.com/wsdjeg/chat.nvim/commit/f04ac99bd9c4479c33faf7dd8066d991988d42cb))


### Bug Fixes

* add -u test/minimal_init.lua to install-deps target ([7720ff2](https://github.com/wsdjeg/chat.nvim/commit/7720ff29806c5fb84e922b78a688b6f01a4125c0))
* add missing log import in routes.lua ([7255307](https://github.com/wsdjeg/chat.nvim/commit/72553079b9cbb37e7cb69d211bed2ddff9280aa7))
* block clear/delete/model/provider/cwd/retry skills when session in progress ([b9a17cf](https://github.com/wsdjeg/chat.nvim/commit/b9a17cf28f25f34a8228060c8160d7de7d2118ef))
* **docs:** use double pipe for TOC tag links in chat.txt ([1acb8dc](https://github.com/wsdjeg/chat.nvim/commit/1acb8dcbdb8d9d7bf98cc8a5169bd5810733ca44))
* **fetch_web:** sanitize non-UTF-8 response to prevent NonUTF8Body API error ([14ec9b0](https://github.com/wsdjeg/chat.nvim/commit/14ec9b0a616b9f5573d1767bf326abd3911cba35))
* first :Chat open enters old session instead of creating new one ([082ce8e](https://github.com/wsdjeg/chat.nvim/commit/082ce8e8c1216da7ed3a303537ba1c6a990f45a3))
* **http:** add connection timeout and prevent high-concurrency timeouts ([254aa7f](https://github.com/wsdjeg/chat.nvim/commit/254aa7f4c731f21a07809b053aee70ed08c43389))
* **http:** check is_allowed_path on full upload path to block .git bypass ([b86d7d7](https://github.com/wsdjeg/chat.nvim/commit/b86d7d71617c909a28f35cabd1e1927b5b05166a))
* **http:** improve reliability for termux background ([7f89e69](https://github.com/wsdjeg/chat.nvim/commit/7f89e69642a9792a71ab5c3244ad30003205572a))
* **http:** validate upload destination is within allowed_path ([2e1a4af](https://github.com/wsdjeg/chat.nvim/commit/2e1a4afdb4c00387fefc40cd91d0cba2677ffb5f))
* **http:** validate upload_dir is absolute and within session cwd ([f25c032](https://github.com/wsdjeg/chat.nvim/commit/f25c032dd62f0e8d98cda385d46412a4ef30b4e2))
* **integration:** use config.storage_dir for all integration state files ([b34045e](https://github.com/wsdjeg/chat.nvim/commit/b34045eec81d1593a14a8c4ea63700d7b40dcc70))
* **log:** wrap all log calls in pcall to prevent flaky CI failures ([d68b863](https://github.com/wsdjeg/chat.nvim/commit/d68b863f1acf026386d4e93b67209edd880a8f24))
* **memory:** use atomic write (tmp+rename) for all save operations ([ce6aee3](https://github.com/wsdjeg/chat.nvim/commit/ce6aee36995407f7e317d9de3dc55cbdcab307dd))
* move list action before plan_id requirement check ([8d37436](https://github.com/wsdjeg/chat.nvim/commit/8d3743688a1625e0d210687629d20b820a9b7db1))
* **progress:** ensure reasoning_content message is saved even without text content ([a45de02](https://github.com/wsdjeg/chat.nvim/commit/a45de02f89eebf3adb4ff6d7a1efc35ca5ce1e30))
* **queue:** skill commands stuck in_progress due to retry loop ([df6d55e](https://github.com/wsdjeg/chat.nvim/commit/df6d55e57f5e72b0bf23c51d13ff21f71f02cd05))
* **search_text:** resolve relative directory against session cwd ([995a382](https://github.com/wsdjeg/chat.nvim/commit/995a382fa5769ca6116482ef0f8c4f7bcd6b93cc))
* **skills:** /clear should not return output text ([47d5321](https://github.com/wsdjeg/chat.nvim/commit/47d5321b256f32b238da36538b0f94205827653f))
* start() no longer auto-creates a session in headless mode ([6e32448](https://github.com/wsdjeg/chat.nvim/commit/6e32448f114c62c3b960357c08630d6f8dd81eeb))
* switch TUI session when current session deleted via HTTP API ([fc56368](https://github.com/wsdjeg/chat.nvim/commit/fc56368a67e74d7837570d6d84799a5db6c8f383))
* **test:** isolate session cache dir to prevent polluting real sessions ([383ab2a](https://github.com/wsdjeg/chat.nvim/commit/383ab2ae720af1bc53c8107186ae893ab101adf5))
* update cache and UI on message deletion, skip streaming message in result window ([230afcf](https://github.com/wsdjeg/chat.nvim/commit/230afcf9efd5e62f2e3454cddd9a1f765f37fe99))
* utf8-safe truncation in fetch_web to prevent broken Chinese chars ([fb890c2](https://github.com/wsdjeg/chat.nvim/commit/fb890c2e0927c2d32c2cd7eda9cdbe30bebc9881))
* **weixin:** fix polling stuck forever when API callback is lost ([4d2064e](https://github.com/wsdjeg/chat.nvim/commit/4d2064e1e4d1b7ce3ff418ca1d635f3590cddda3))
* **weixin:** fix re-login connection failure after session expiry ([52ba336](https://github.com/wsdjeg/chat.nvim/commit/52ba336b708c1a038699a9247ea6579b4f2445f6))
* **weixin:** handle session expiry properly to avoid repeated login ([a9a4f23](https://github.com/wsdjeg/chat.nvim/commit/a9a4f23c189cae76aa92a6a5c66d562f97c2ba18))
* **windows:** handle externally deleted current session on :Chat ([d2ec27d](https://github.com/wsdjeg/chat.nvim/commit/d2ec27d6ee23a81b8f0038ec1100a1e53b7fbd6b))


### Code Refactoring

* **curl:** add unified curl module ([26af1d5](https://github.com/wsdjeg/chat.nvim/commit/26af1d587432dba6b13283676182d2ba0365f609))
* **curl:** migrate batch 1 providers to curl.build_request() ([806574c](https://github.com/wsdjeg/chat.nvim/commit/806574ca08825348ecb620d6d8174df36f606094))
* **curl:** migrate batch 2 providers to curl.build_request() ([a98af2b](https://github.com/wsdjeg/chat.nvim/commit/a98af2b65ef70f94ba63782ce9efc29022129bdf))
* **curl:** migrate integrations batch 1 to curl.build_request() ([a60988a](https://github.com/wsdjeg/chat.nvim/commit/a60988a682c2d54f3775126b48776192cdd36b40))
* **curl:** migrate integrations batch 2 to curl.build_request() ([ef1267c](https://github.com/wsdjeg/chat.nvim/commit/ef1267c6e4ff8ab91c9486ca3b09cea303f63144))
* **curl:** migrate MCP streamable_http transport to curl.build_request() ([a574bcb](https://github.com/wsdjeg/chat.nvim/commit/a574bcb72fd8f51e9f8290e229a6a665fecafce8))
* **curl:** migrate sessions/share.lua to curl.build_request() ([8a1301e](https://github.com/wsdjeg/chat.nvim/commit/8a1301e2d9e67c51f17718a64f474acc143e4c22))
* **curl:** replace body_inline with stdin_body, body= means inline ([e1d1ff3](https://github.com/wsdjeg/chat.nvim/commit/e1d1ff3a88b5f9f4a2f25985aad495bce6a18950))
* **curl:** unify curl usage in tools via curl.is_available() and curl.build_request() ([6c25ce8](https://github.com/wsdjeg/chat.nvim/commit/6c25ce865ba8560ca33966aa53966506fe6e2979))
* **curl:** unify error code tables in openai.lua and retry.lua ([5728a74](https://github.com/wsdjeg/chat.nvim/commit/5728a74d73305147badf33eb8aa4ca371ed056c5))
* **memory:** extract shared similarity module with Levenshtein fallback ([7a0f239](https://github.com/wsdjeg/chat.nvim/commit/7a0f23960889ee31824c5ad4105e8d0442f37420))
* **skills:** enforce AGENTS.md-first workflow in setup-nvim-plugin-test ([00cf904](https://github.com/wsdjeg/chat.nvim/commit/00cf904bb7eb961b4b632905393546a2c0e2c540))
* **skills:** reference chat.nvim config file paths in release-please action ([ee62dff](https://github.com/wsdjeg/chat.nvim/commit/ee62dff20036a4b594f54951feb4a39a86f2b9b2))
* unify storage paths under top-level storage_dir config ([d72403e](https://github.com/wsdjeg/chat.nvim/commit/d72403ef27e2f6ff4540bfc448382c555bdcace4))
* **weixin:** remove POST /weixin/credentials endpoint ([18ef595](https://github.com/wsdjeg/chat.nvim/commit/18ef595aa8772d9346a72e43f46c39b0ebb4801b))
* **weixin:** remove redundant /weixin/qrcode route ([d897c15](https://github.com/wsdjeg/chat.nvim/commit/d897c15011a0ed16ef83981427523f2228fb405b))
* **weixin:** remove unused message field from start_qr_login callback ([d35f1bc](https://github.com/wsdjeg/chat.nvim/commit/d35f1bcee5b4eee78e76f870d697914008f4b9f8))


### Performance Improvements

* **volcengine:** add curl timeout and nodelay options for coding plan ([cacaa5c](https://github.com/wsdjeg/chat.nvim/commit/cacaa5c7d7273471d31f82f0e365f81594dc3982))


### Documentation

* add cleared_at field to http.md and doc-sync rule to AGENTS.md ([c5cf876](https://github.com/wsdjeg/chat.nvim/commit/c5cf87630d8fc56d69b948abb601a050a622c097))
* add connected status to weixin login/status API docs ([278beed](https://github.com/wsdjeg/chat.nvim/commit/278beed49be673c2ae05152872ab111fa78e279d))
* add DELETE /weixin/credentials endpoint to HTTP API docs ([b567d2e](https://github.com/wsdjeg/chat.nvim/commit/b567d2e2897fb4268147489a1b2b12c267154b91))
* add git_rebase tool and skills system documentation ([209d3b5](https://github.com/wsdjeg/chat.nvim/commit/209d3b54eb3446e90935a91c71b2c4fe73cc3374))
* add no manual tags rule to Release section ([2e369fa](https://github.com/wsdjeg/chat.nvim/commit/2e369fa70c78dfc19984efe45b924b7233cfcf8c))
* add release workflow steps to AGENTS.md ([d3899e1](https://github.com/wsdjeg/chat.nvim/commit/d3899e1ecf3356e87c7b796d56cab5a04d5e314d))
* add remote=origin to release fetch step ([29a4cc2](https://github.com/wsdjeg/chat.nvim/commit/29a4cc2cc074744aa15f4a2ca5b2b89836e06506))
* add reset step before rebase in release workflow ([306a939](https://github.com/wsdjeg/chat.nvim/commit/306a93992d6d2928a13fbdc8ef5afbd471cee009))
* add runtime skills documentation to usage guide ([267d5cc](https://github.com/wsdjeg/chat.nvim/commit/267d5cc09b2fb2db239178e47500cdebeba16b5d))
* add screenshot and description to README header ([b76019d](https://github.com/wsdjeg/chat.nvim/commit/b76019da5804558b9942d90fe5a5536418f63462))
* add test configuration guidelines to AGENTS.md ([65b2c1c](https://github.com/wsdjeg/chat.nvim/commit/65b2c1c92fd56b88c743f62e67a63467e65d8e5d))
* add verified commands to AGENTS.md and fix README ([05ad80e](https://github.com/wsdjeg/chat.nvim/commit/05ad80e0b6bc37df4cd05a9cbce165c99ba0e88b))
* add weixin HTTP API endpoints to http.md ([b8ea9e1](https://github.com/wsdjeg/chat.nvim/commit/b8ea9e1af87a34881c2252fcc2e870b5fa24d501))
* **agents:** add PATTERN usage for test tool syntax ([f6a5faa](https://github.com/wsdjeg/chat.nvim/commit/f6a5faa618e5b37122c28c9c8f415263614fb145))
* align README format with picker.nvim style ([d863c51](https://github.com/wsdjeg/chat.nvim/commit/d863c51795d41b087d37dd74c66abe85c643ca98))
* fix broken links, missing tool docs, and stale descriptions for release ([4e4286d](https://github.com/wsdjeg/chat.nvim/commit/4e4286d5b0ea67a9f9455649db4304891ce7708b))
* fix HTTP API example in README ([f40ad04](https://github.com/wsdjeg/chat.nvim/commit/f40ad04c0964f46b4edacefb9b80ea07c3498dec))
* fix release step 3 from merge to rebase ([82f32da](https://github.com/wsdjeg/chat.nvim/commit/82f32da529e8740b2587da87753d9bd194448961))
* fix release workflow step 3, use merge instead of invalid rebase ([2b13235](https://github.com/wsdjeg/chat.nvim/commit/2b13235ca480ae187219034ded3d7b2894fdc4c2))
* remove removed weixin/credentials endpoint and fix state file path ([3f50728](https://github.com/wsdjeg/chat.nvim/commit/3f50728971d79315bec5a10d6bbb8684cab7c838))
* rewrite README with structured sections and doc links ([37592c6](https://github.com/wsdjeg/chat.nvim/commit/37592c6a5c2057022063f3202586cc2fb93a5e41))
* simplify AGENTS.md command section, remove duplicate LuaRocks in README ([df344bc](https://github.com/wsdjeg/chat.nvim/commit/df344bcbea1171f883bde22529b125c77fc45c07))
* **skill:** add plan tool hint for setup-nvim-plugin-test skill ([545fe06](https://github.com/wsdjeg/chat.nvim/commit/545fe0621ff8a229d75dffbd661a30e411c141eb))
* sync chat.txt with docs/ directory updates since 5548552 ([9bf9200](https://github.com/wsdjeg/chat.nvim/commit/9bf9200ae82e51488d30263607ad0669d6f00f57))
* update configuration for storage_dir derivation ([86d5d90](https://github.com/wsdjeg/chat.nvim/commit/86d5d907e0097dbb5d3037767d1cf87e1ba2156e))
* update custom provider example to use curl.build_request ([9897d74](https://github.com/wsdjeg/chat.nvim/commit/9897d749dc4742038e5080adca0e8d4b74587a92))
* use git tool calls instead of raw commands in release steps ([1feeff4](https://github.com/wsdjeg/chat.nvim/commit/1feeff4a495ce1d32f3de4976d0e341891863b6b))
* use plain text title instead of logo image ([30961f6](https://github.com/wsdjeg/chat.nvim/commit/30961f6677a582c6da0d76058d54d51d7eb5827d))


### Tests

* add plan tool handler tests ([978c9ae](https://github.com/wsdjeg/chat.nvim/commit/978c9ae3221f213b04db8b60d6015264db0edbd8))
* **memory:** add comprehensive tests for session isolation, promote, TTL ([8c6db14](https://github.com/wsdjeg/chat.nvim/commit/8c6db146f2e7a97d3aa92294ebe2d0ac197ae290))
* use independent storage_dir in http_spec and minimal_init ([6529890](https://github.com/wsdjeg/chat.nvim/commit/65298908c2847ed910327204ca4c295556161c7d))

## [1.8.0](https://github.com/wsdjeg/chat.nvim/compare/v1.7.0...v1.8.0) (2026-07-10)


### Features

* add auto-retry for LLM requests on connection errors and timeouts ([628b991](https://github.com/wsdjeg/chat.nvim/commit/628b991d50185382f30ac0488e9531d1b17c4754))
* add start() to init backend without opening UI ([29e3d6e](https://github.com/wsdjeg/chat.nvim/commit/29e3d6e07a390c7c49771e17ab39dd928789a9e1))
* **config:** add render_markdown option ([2051e61](https://github.com/wsdjeg/chat.nvim/commit/2051e61c6fa898afa7ee6337fa936f76d19058f7))
* **picker:** add chat_cwd source to search sessions by cwd ([dbe634f](https://github.com/wsdjeg/chat.nvim/commit/dbe634fd62135fbe89182a342f9ff781bed91050))
* **scheduler:** add skip_if_busy option for periodic tasks ([3f80eb8](https://github.com/wsdjeg/chat.nvim/commit/3f80eb8189754da03713a7c5c6db18b393389ad8))
* **tools:** add search to get_history tool ([b472aaf](https://github.com/wsdjeg/chat.nvim/commit/b472aaf1fcf6b7137c50566806f8447e50ec7751))
* **tools:** add str_replace action to write_file tool ([38e66b7](https://github.com/wsdjeg/chat.nvim/commit/38e66b7bd2b01b03bebf47da4b47739def3491da))
* **user_profile:** enhance tool description for arbitrary user lookup ([bc70f1e](https://github.com/wsdjeg/chat.nvim/commit/bc70f1e30a7dbb3da89c7d38c6c02210a0112f9e))
* **user:** add user profile (人物画像) feature ([a525800](https://github.com/wsdjeg/chat.nvim/commit/a525800ca571296b1c34947b4f4e0be8e4d2efc5))
* **windows:** add &lt;leader&gt;fj keymap for chat_project picker ([a794e9a](https://github.com/wsdjeg/chat.nvim/commit/a794e9ae4c1d03764a09ee9de253b6b92100669d))
* **windows:** add session title rename and display ([7133568](https://github.com/wsdjeg/chat.nvim/commit/7133568372e388a312946d27a00e6311902b5a53))
* **windows:** add signcolumn to result and prompt windows ([1de3bde](https://github.com/wsdjeg/chat.nvim/commit/1de3bdeb96dc2345339f146f99424620842ed126))
* **windows:** enable markdown filetype and RenderMarkdown for result buffer ([d345c10](https://github.com/wsdjeg/chat.nvim/commit/d345c107e98b3739a278235cad141463f6d3f3bd))


### Bug Fixes

* **context:** validate tool_call/tool_result pairing after truncation ([c0d7cbd](https://github.com/wsdjeg/chat.nvim/commit/c0d7cbd2afe9afead6a6683d2f3690ff49faa455))
* correct error message in set_session_model and normalize cwd paths ([65e12fb](https://github.com/wsdjeg/chat.nvim/commit/65e12fb81b8e9cbb2cff4860c45512c9de85652c))
* fix testSaveAndInitRoundTrip by avoiding cancel() side-effect on disk ([f3947f7](https://github.com/wsdjeg/chat.nvim/commit/f3947f70e7872921f3927c725e49e7dd5d219133))
* **http:** add status text mapping and fix send_error JSON encoding ([2a426e8](https://github.com/wsdjeg/chat.nvim/commit/2a426e86bf9217a360b08779b35059b6800ed3db))
* **http:** handle bind and listen errors properly ([e2bf799](https://github.com/wsdjeg/chat.nvim/commit/e2bf7990edab96662c31add80a8421a0e021d018))
* **http:** prevent client hang on route handler errors ([e6e1bd1](https://github.com/wsdjeg/chat.nvim/commit/e6e1bd1843f4269b7f02b860d29fc2820e90ea53))
* **http:** replace synchronous file I/O with async uv.fs_* in raw handler ([3b1b7cd](https://github.com/wsdjeg/chat.nvim/commit/3b1b7cdb50e74dae1514b72a30aea751191821e6))
* **http:** use consistent regex patterns for route matching ([5bd4d6e](https://github.com/wsdjeg/chat.nvim/commit/5bd4d6eccc1c9e5547ce0d0e2538838413870c52))
* prevent double-close in HTTP server and improve MCP error handling ([0b6352a](https://github.com/wsdjeg/chat.nvim/commit/0b6352a7d99ff29bfd44ece73d8c8743acd8987c))
* queue timer delay on idle sessions ([b780c93](https://github.com/wsdjeg/chat.nvim/commit/b780c93665275d5b198d76ab6000091fb88e1aad))
* remove duplicate code blocks in storage, tools, and windows ([f6ea301](https://github.com/wsdjeg/chat.nvim/commit/f6ea301f2782c4628b7c9a381aad9071f2bab23b))
* remove duplicate incomplete if statement in make.lua ([58dece9](https://github.com/wsdjeg/chat.nvim/commit/58dece929ad9bdd4c66dea84d03604dabc9320f9))
* reset retry count on successful response ([9f8849e](https://github.com/wsdjeg/chat.nvim/commit/9f8849e2022bc973cd090cf6d62a66710e5cbaf3))
* resolve 13 code quality and safety issues across codebase ([356bfc5](https://github.com/wsdjeg/chat.nvim/commit/356bfc5305d206580b92c67e2cd5b99e3938be53))
* **tools:** handle stringified JSON array in git_add path ([0c12c5c](https://github.com/wsdjeg/chat.nvim/commit/0c12c5cd0a640a6d6555b0bc33efb35555092657))
* **windows:** disable number option in prompt and result windows ([20e7530](https://github.com/wsdjeg/chat.nvim/commit/20e7530277ea9c99494a3145d1d4ad0732a114d0))
* **windows:** restore title badge characters in prompt window ([924a539](https://github.com/wsdjeg/chat.nvim/commit/924a53995194a89a3c428b65cccd88915cbe2fd0))
* **windows:** restore title badge characters in result window ([c977576](https://github.com/wsdjeg/chat.nvim/commit/c97757661aed28dfb7142cf4aab49b7a3a927c81))


### Code Refactoring

* **http:** use response.send_raw for raw responses in routes ([cf744f0](https://github.com/wsdjeg/chat.nvim/commit/cf744f088922fdde6409a50a6b93860b24e05f39))
* **integrations:** move state files to chat.nvim/integration/ ([da7df4a](https://github.com/wsdjeg/chat.nvim/commit/da7df4af6324a7723df2e8eb68f0624f4c0bea89))
* move memory and session storage from cache to data dir ([70af89d](https://github.com/wsdjeg/chat.nvim/commit/70af89d30dc6d1b1365dba31312639511adcf200))
* **picker:** merge chat_project source into chat ([dc10c02](https://github.com/wsdjeg/chat.nvim/commit/dc10c02c5c3fc3de163d8f0a6c937fc775856176))
* **picker:** rename chat_cwd to chat_project ([503744c](https://github.com/wsdjeg/chat.nvim/commit/503744cedc669462fd1a6696436325a1c6d2b5c6))
* **plugin:** remove redundant local variable in unbridge command ([d7b58b7](https://github.com/wsdjeg/chat.nvim/commit/d7b58b7fe192e2f6b3885ac63db42149b04757ec))
* remove Case 2 orphaned tool_calls stripping in context truncation ([1385d40](https://github.com/wsdjeg/chat.nvim/commit/1385d4049f3d78022338ff1b91e0aa7b5cd9fc17))
* **retry:** always append error message with retry hint ([74d304f](https://github.com/wsdjeg/chat.nvim/commit/74d304f08f56caaa8c726999eb54d7502180ed38))
* **sessions:** move session cache to sessions subdirectory ([f96b828](https://github.com/wsdjeg/chat.nvim/commit/f96b828421d7b962a39dddab871b84182583f100))
* **test:** replace stdpath('cache') with stdpath('data') ([bbebda7](https://github.com/wsdjeg/chat.nvim/commit/bbebda7832a09b724e7b58ae3740c4d2c6cd948e))
* **user:** do not auto-detect user id when config id is empty ([4064560](https://github.com/wsdjeg/chat.nvim/commit/4064560634e2b107cdc7fdb8e0e79e7b20357e60))
* 重写定时任务为独立 uv.timer 架构 ([e704fcd](https://github.com/wsdjeg/chat.nvim/commit/e704fcdb53242121fca9f2a5e9854a63e98b8dfc))


### Documentation

* add forbidden features section to AGENTS.md ([8258626](https://github.com/wsdjeg/chat.nvim/commit/825862687c6b3d34c17a341b92c5d6983f37a65a))
* add make test step before commit in workflow ([ae8faf8](https://github.com/wsdjeg/chat.nvim/commit/ae8faf833a927f776ac0c4c6184dee47ee631687))
* fix consistency issues between docs and code ([de6ada5](https://github.com/wsdjeg/chat.nvim/commit/de6ada56ebee52bab88b18f9a366f98b889d7692))
* fix DeepSeek models, custom protocol example, and protocol path ([31b73e7](https://github.com/wsdjeg/chat.nvim/commit/31b73e7079c61618f28249fe80c780eedbc46bf3))
* fix Discord chunk size, protocol path, and queue description in help ([5548552](https://github.com/wsdjeg/chat.nvim/commit/5548552050011bee130edddf2e168ddaef5d3bf0))
* fix message queue flow diagram and DeepSeek models in API docs ([7571a85](https://github.com/wsdjeg/chat.nvim/commit/7571a85e654e3fb779149352f535a923703dd59c))
* fix session JSON structure and result window keybindings ([184151a](https://github.com/wsdjeg/chat.nvim/commit/184151ab7a0a9cb935d377cd6330b8d31e72b1ef))
* fix Usage and Providers order to match TOC ([265dcca](https://github.com/wsdjeg/chat.nvim/commit/265dcca5dbf1d97e092613f71a5cd80338e77252))
* reorganize AGENTS.md for clarity and brevity ([c0795eb](https://github.com/wsdjeg/chat.nvim/commit/c0795eb8b1d29ea80a578e94f655d4f6fda339ee))
* sync documentation list with left sidebar TOC order ([e14baf3](https://github.com/wsdjeg/chat.nvim/commit/e14baf33be0248096db4b62681136f5afe3acea7))
* sync documentation with recent feature updates ([013c922](https://github.com/wsdjeg/chat.nvim/commit/013c92264b15c92f3eddac5b9058cdaec0a352bc))
* update auto-retry documentation for error message behavior ([e6a893e](https://github.com/wsdjeg/chat.nvim/commit/e6a893ecab929d9703af2aa626e245ef10ec2756))
* update docs for user_profile, schedule_task, and new features ([4dea369](https://github.com/wsdjeg/chat.nvim/commit/4dea369c855f4fc09a5c5119c227c28f88c3e903))


### Tests

* add scheduler and schedule_task test specs ([a5f8373](https://github.com/wsdjeg/chat.nvim/commit/a5f837302e01aed91707877865f1c46f5a113877))

## [1.7.0](https://github.com/wsdjeg/chat.nvim/compare/v1.6.0...v1.7.0) (2026-06-21)


### Features

* add copy_file tool + create_directory, file_info, list_directory tools ([4c11822](https://github.com/wsdjeg/chat.nvim/commit/4c118225111a90d60aaffb1dbd35192b6c4d593f))
* add move_file tool with comprehensive tests ([694ca3d](https://github.com/wsdjeg/chat.nvim/commit/694ca3df529145a85277243d68705b8076bc95c7))
* add officecli tool ([10163ce](https://github.com/wsdjeg/chat.nvim/commit/10163ce5c8667cbcc0cbdca3d21b1af1ad40d229))
* add tool_stream option to volcengine_coding_plan provider ([74129cc](https://github.com/wsdjeg/chat.nvim/commit/74129cc47c6ea0f96e8a627be3991907e19f795d))
* **api:** add GET /sessions/:id/raw endpoint ([bc6c6c5](https://github.com/wsdjeg/chat.nvim/commit/bc6c6c5d81f615e49cd0d524abe2c258e7c26d8b))
* **make:** block make execution if Makefile modified after user message ([f617721](https://github.com/wsdjeg/chat.nvim/commit/f61772129b30ca3e1828c405d3b1bfe94da2d6c4))
* **picker:** use session title when available ([91b5cb1](https://github.com/wsdjeg/chat.nvim/commit/91b5cb18170f519624b3bfea3a39f0332357462d))
* **plan:** add pause/resume actions and project isolation filtering ([a90fd90](https://github.com/wsdjeg/chat.nvim/commit/a90fd90918c2dc25e9188aeda4d44657b867ccbf))
* **providers:** add max_tokens config for minimax, kimi, glm models ([b732a3d](https://github.com/wsdjeg/chat.nvim/commit/b732a3d0da442a44d9a63bc7784a15190f3676c0))
* **providers:** add max_tokens support for volcengine_coding_plan ([5cb6081](https://github.com/wsdjeg/chat.nvim/commit/5cb608100e1b1338cf75074855c387f395db4d18))
* **providers:** add volcengine_coding_plan provider ([a4f6346](https://github.com/wsdjeg/chat.nvim/commit/a4f63461d9319c6c0d21b898e6d9a26d18835934))
* **providers:** update deepseek models and add max_tokens config ([f9af562](https://github.com/wsdjeg/chat.nvim/commit/f9af5621d3838fc5a0023afee9e332aed3f3740c))
* **queue:** add has_pending function to check pending messages ([2ffa379](https://github.com/wsdjeg/chat.nvim/commit/2ffa379b5ba5b4cae0766dfab744277646d0a8cb))
* **sessions:** add session pin status support ([5f89e0b](https://github.com/wsdjeg/chat.nvim/commit/5f89e0ba0cf525ec6bfaebfeebdb6e1ef2406ceb))
* **sessions:** add session.title field with API support ([3989438](https://github.com/wsdjeg/chat.nvim/commit/3989438929a8bbc2fc46db9f3108bcd599c74594))
* **tools:** add get_weather tool ([90df79a](https://github.com/wsdjeg/chat.nvim/commit/90df79a1aa5f6c57affa2db054fa24745be6b08f))
* **tools:** improve officecli view command ([0b4314d](https://github.com/wsdjeg/chat.nvim/commit/0b4314d8608ae792c8b5a34caf8c4d12432278f9))


### Bug Fixes

* add missing 'end' in search_text.lua causing module load failure ([1f6495a](https://github.com/wsdjeg/chat.nvim/commit/1f6495afea77a660b7719b56ab6751d7833ddfd8))
* append assistant tool_calls message to storage ([f7ce868](https://github.com/wsdjeg/chat.nvim/commit/f7ce868749c0a2f07ee98855759f3e2f7e01801b))
* fix api_key for baidu and cherryin providers ([bd55f5a](https://github.com/wsdjeg/chat.nvim/commit/bd55f5a318f0746b148d3fc7daf18111018eab59))
* fix officecli tool command ([6529ff3](https://github.com/wsdjeg/chat.nvim/commit/6529ff35750be02c3d8200294c7819368c949bab))
* **formatter:** align multiline error messages with prefix ([2067190](https://github.com/wsdjeg/chat.nvim/commit/20671903c12823d9121eaa11bb507b88ab4257c4))
* git_add path array handling — remove oneOf, add stringified array defense ([fe003e8](https://github.com/wsdjeg/chat.nvim/commit/fe003e8a2069cfed13012041b51846744d140b23))
* handle nil jobid in request functions ([a782068](https://github.com/wsdjeg/chat.nvim/commit/a78206812d253f696339edb3fd757e12f63db020))
* handle nil timer in message queue ([e5e2b57](https://github.com/wsdjeg/chat.nvim/commit/e5e2b57968c2b05724baa3c6547af1003cccadb3))
* **http:** add missing config import in routes.lua ([ead389c](https://github.com/wsdjeg/chat.nvim/commit/ead389ca1e4da9bb7b879ec149ea825ba610d433))
* **http:** check queue when returning in_progress status ([a854215](https://github.com/wsdjeg/chat.nvim/commit/a854215c612b33e4ebc6ae3f2110bf74b6620974))
* **http:** correct cwd and pin endpoint implementations ([809eea4](https://github.com/wsdjeg/chat.nvim/commit/809eea49544a9ca3e8db04611cd2c646bfdd7235))
* **http:** use response.parse_headers instead of routes.parse_headers ([e10007a](https://github.com/wsdjeg/chat.nvim/commit/e10007a9974b9114edea8c3f8893dc2a47f52f20))
* **plan:** add nil check for lessons in review_plan ([b4ab361](https://github.com/wsdjeg/chat.nvim/commit/b4ab361de7e23147c2d90e6a9686d7dfaf34b7e3))
* **progress:** actually add tool_calls to message ([72f3fe4](https://github.com/wsdjeg/chat.nvim/commit/72f3fe48a96e5dae31fa4dcb969d06606adf3e35))
* **progress:** handle pure tool_calls without content ([f4c68b4](https://github.com/wsdjeg/chat.nvim/commit/f4c68b4b68767f764db9fb3c31e8a133c2b4c3f7))
* **progress:** handle reasoning_content for tool_calls in thinking mode ([8e21096](https://github.com/wsdjeg/chat.nvim/commit/8e21096e18d60c30c421e817bad83448cf637c42))
* **protocol:** append error message on non-zero exit code ([a4044ef](https://github.com/wsdjeg/chat.nvim/commit/a4044efc809c934f55dafe72054ded244390c603))
* **protocol:** save error messages to session history ([ecac625](https://github.com/wsdjeg/chat.nvim/commit/ecac625a13361af562eecdb3e23a4bdce3f3bc75))
* remove duplicate code in progress.lua ([62bbd33](https://github.com/wsdjeg/chat.nvim/commit/62bbd339bea8a78963b328b3ce7e7b98e5d09e1b))
* remove duplicate message append in tool_call_done ([bdaf260](https://github.com/wsdjeg/chat.nvim/commit/bdaf26064c4d576f2257f5184e7a9f06f8efc601))
* replace JSON Schema oneOf with simple types and add defensive string→array handling ([b163870](https://github.com/wsdjeg/chat.nvim/commit/b163870c206d7757a9f070041583600af2fb739c))
* replace shell-based dependency install with cross-platform Lua script ([eca7222](https://github.com/wsdjeg/chat.nvim/commit/eca7222c9f5817e2ac592157147b0786d4062dcc))
* **search_text:** strict type validation for array params, remove auto-conversion ([5509368](https://github.com/wsdjeg/chat.nvim/commit/55093683910f28a3d6b8b701c94318dde19ec92e))
* **sessions:** add error message when tool call parsing fails ([4f28149](https://github.com/wsdjeg/chat.nvim/commit/4f281490a66f70ab6999676208ffda101d25d139))
* **sessions:** handle nil result from tools.call ([0a733a9](https://github.com/wsdjeg/chat.nvim/commit/0a733a9b6ea4d7d88efd5d4e061be0d4b7ebb9d9))
* **sessions:** persist session cache after local message append ([f896d15](https://github.com/wsdjeg/chat.nvim/commit/f896d15994ae3ec8ffbb1235223033dec98ff0d3))
* **sessions:** persist session cache after sending message ([a952d5b](https://github.com/wsdjeg/chat.nvim/commit/a952d5bffa5f2bfca5fb593c07b59cc4c1a585be))
* **sessions:** use error field for tool call parsing errors ([18d9567](https://github.com/wsdjeg/chat.nvim/commit/18d9567e1b327142088ebc6f69c8676d03c10295))
* simplify makefile to use cross-platform Lua installer ([d48659d](https://github.com/wsdjeg/chat.nvim/commit/d48659d7821bcc25c5c3e733badbc155b58442a1))
* **tools:** add encoding='gbk' for make tool on Windows ([f9c9743](https://github.com/wsdjeg/chat.nvim/commit/f9c97431d8d76ee11042bb9c11632c0c88764bf5))
* **util:** add nil check in transform function to prevent pairs() error ([f4ba500](https://github.com/wsdjeg/chat.nvim/commit/f4ba500737c1566fd0721a758cb40c4367f12d1a))
* **volcengine:** correct glm-5.2 max_tokens to 128000 ([b2825fd](https://github.com/wsdjeg/chat.nvim/commit/b2825fdb1bf3d281465260c622d8b9bf54079ddd))


### Code Refactoring

* **http:** remove old http.lua after split ([b1deac9](https://github.com/wsdjeg/chat.nvim/commit/b1deac9eab554ed4acfe11a017c5ef13121accd9))
* **http:** split handle_request into per-endpoint functions ([97e45a2](https://github.com/wsdjeg/chat.nvim/commit/97e45a2214732494dd60fbb84370f57eb94d4ad6))
* **http:** split http.lua into http/*.lua ([ef791b6](https://github.com/wsdjeg/chat.nvim/commit/ef791b693c411baef77e4abc24865300ee1c4ad2))
* **providers:** use thinking config object for volcengine ([3d10041](https://github.com/wsdjeg/chat.nvim/commit/3d10041cf483a09a20068d99ad9a3e33d9f32d62))
* **sessions:** remove duplicate exports in init.lua ([b2f989c](https://github.com/wsdjeg/chat.nvim/commit/b2f989c9a3e276883f6dc6167ac22ff19184844b))
* use vim.uv.fs_copyfile for binary-safe file operations ([00f6acb](https://github.com/wsdjeg/chat.nvim/commit/00f6acb36ee572ad3fede10f0799183fd18ad2b1))


### Documentation

* add individual tool documentation pages ([a4393ef](https://github.com/wsdjeg/chat.nvim/commit/a4393ef4dbb33ef6e439c5d7ac3360fae851a99c))
* add last_user_message_time field to ChatSession type ([012bc2f](https://github.com/wsdjeg/chat.nvim/commit/012bc2f85255446a2cee5a48de27ec4fde137310))
* **api:** rewrite HTTP API docs in English to match actual implementation ([64a077c](https://github.com/wsdjeg/chat.nvim/commit/64a077caef35a40ed5685c3a6fd5931c3efe95bb))
* **api:** rewrite HTTP API documentation to match actual implementation ([22aa8b5](https://github.com/wsdjeg/chat.nvim/commit/22aa8b5c36ec2897c8925e07f6e2bc0c8954778a))
* enhance AGENTS.md with stricter development guidelines ([b31bc8d](https://github.com/wsdjeg/chat.nvim/commit/b31bc8d19fecf8927f365a9d6e83439ab508003f))
* optimize AGENTS.md for AI-friendly format ([a4c25cb](https://github.com/wsdjeg/chat.nvim/commit/a4c25cb279b437e68e34311572ec1a5a9e14067a))
* remove duplicate Endpoints table in API index ([e289a0d](https://github.com/wsdjeg/chat.nvim/commit/e289a0d04be6852862fea7d34a829afde3ed7d28))
* **tools:** add new tools to index table ([841a3b4](https://github.com/wsdjeg/chat.nvim/commit/841a3b4bd34db6200507e95794da32fee5f1b0f9))

## [1.6.0](https://github.com/wsdjeg/chat.nvim/compare/v1.5.0...v1.6.0) (2026-05-03)


### Features

* add aliyuncs_coding_plan provider ([2fc5570](https://github.com/wsdjeg/chat.nvim/commit/2fc557028c7f3421d2737be267d396e6f51e2bf8))
* **api:** add /providers endpoint to HTTP API ([132887a](https://github.com/wsdjeg/chat.nvim/commit/132887a8a5fcac5db46f731999220f1609e91bde))
* **api:** add GET /sessions/:id endpoint ([27447ad](https://github.com/wsdjeg/chat.nvim/commit/27447ad699f8f81aec0e0a94a1ec7066832176aa))
* **api:** add PUT /session/:id/cwd endpoint ([23d2c0c](https://github.com/wsdjeg/chat.nvim/commit/23d2c0ca3ce58feac31457ca16edee14870ce072))
* **http:** add GET /messages API to retrieve session messages ([901a4b5](https://github.com/wsdjeg/chat.nvim/commit/901a4b53710b60aacd81b2c3a98c92849bc7b491))
* **http:** add in_progress field to sessions endpoint ([3237330](https://github.com/wsdjeg/chat.nvim/commit/3237330432a1d73a4a55fe0359909d5f9ef1967c))
* **http:** add POST /session/:id/clear endpoint ([b06ab16](https://github.com/wsdjeg/chat.nvim/commit/b06ab16579099bb4829ec02755c50ee178f13b72))
* **http:** add PUT endpoints for provider and model ([564f928](https://github.com/wsdjeg/chat.nvim/commit/564f928761c817777e2ca548928716220fef54a4))
* **http:** add session management endpoints ([cc042f5](https://github.com/wsdjeg/chat.nvim/commit/cc042f59db898b92448917b3ce01d5f8e6238da7))
* **http:** add since parameter to /messages endpoint ([89fcfb1](https://github.com/wsdjeg/chat.nvim/commit/89fcfb15f1206a709658b62dac0894fe1ad39aef))
* **http:** add stop and retry API endpoints ([d093be7](https://github.com/wsdjeg/chat.nvim/commit/d093be7d62e7ca53679ae52ef8d7e1719281ef98))
* **http:** return full session info from /session/new ([29286c0](https://github.com/wsdjeg/chat.nvim/commit/29286c00081aab52e0dcc7480a7a7a01e9ddf2ee))
* **integrations:** add unbridge command ([09af069](https://github.com/wsdjeg/chat.nvim/commit/09af0690faab9d4e7233d89e360e262e9409ac11))
* **picker:** add &lt;C-t&gt; keymap to open session cache in new tab ([9227619](https://github.com/wsdjeg/chat.nvim/commit/9227619c550750086972f741d108793ec87de878))
* **providers:** add qwen3.6-plus to aliyuncs_coding_plan models ([54aba93](https://github.com/wsdjeg/chat.nvim/commit/54aba934a632ef368f3a84415dfca58ff163b9e0))
* **providers:** add xiaomi mimo provider ([ff2ab95](https://github.com/wsdjeg/chat.nvim/commit/ff2ab95c6581fa07aa418d060cb457ede1d3ac4b))
* **providers:** add xiaomi_token_plan provider ([79a1387](https://github.com/wsdjeg/chat.nvim/commit/79a138768d34e22ce6d98a96381db5b0128b87ce))
* **providers:** enable tool_stream for aliyuncs coding plan ([e41e1b8](https://github.com/wsdjeg/chat.nvim/commit/e41e1b87b906dec9a60aef1f120bcc6e1c69f7ce))
* **providers:** update xiaomi mimo models and add thinking support ([03801a3](https://github.com/wsdjeg/chat.nvim/commit/03801a39c507591c7bbdb41bc61c9deb701bab0f))
* **tools:** add get_time tool ([404335e](https://github.com/wsdjeg/chat.nvim/commit/404335e64017c322559b0c8dc9cc1e97731fa86c))
* **tools:** add lsp_diagnostics tool ([b834109](https://github.com/wsdjeg/chat.nvim/commit/b834109e4ccd6bf7f1d586d2b051b5769dbe5958))
* **tools:** use structured XML output for read_file tool ([03d4c43](https://github.com/wsdjeg/chat.nvim/commit/03d4c43d36b41a2d3418927abe67da9b78db94ca))
* **windows:** add &lt;leader&gt;fr picker keymap to result buffer ([a75c525](https://github.com/wsdjeg/chat.nvim/commit/a75c52534f2d3227a03853e03dd44da822103996))


### Bug Fixes

* **agents:** restore missing Memory rules and remove duplicate Tools section ([457aef2](https://github.com/wsdjeg/chat.nvim/commit/457aef2a932c088c2b86ce7f45d09885126e44c1))
* **anthropic:** auto-execute tool calls from streaming response ([d3a3b61](https://github.com/wsdjeg/chat.nvim/commit/d3a3b61569d59cf6e4c3c3e4a98a1ab9ca2f51eb))
* **anthropic:** cleanup session job on exit ([6bc0cde](https://github.com/wsdjeg/chat.nvim/commit/6bc0cde2aaddb9a7fd569572565cb8527fac7176))
* **anthropic:** correct index calculation and message format ([c00c4f8](https://github.com/wsdjeg/chat.nvim/commit/c00c4f8db9d0cf4170ac58de60f973cbbea6dca1))
* **anthropic:** correct tool call and tool result format ([ce44024](https://github.com/wsdjeg/chat.nvim/commit/ce44024ed2096df3e0ef01148a5d572c2e88820f))
* **anthropic:** normalize usage fields and improve error handling ([7279167](https://github.com/wsdjeg/chat.nvim/commit/72791678c18b55ab27be82856ce977b0ac21d0e2))
* **anthropic:** support thinking content streaming ([79ae824](https://github.com/wsdjeg/chat.nvim/commit/79ae824c2827c4ec06060e4b0c2a5f18fdac33b0))
* **docs:** restore broken index.md homepage ([73894b3](https://github.com/wsdjeg/chat.nvim/commit/73894b3d4d075d5a4038ab7727443a450029085f))
* fix anthropic_messages function ([a827d8e](https://github.com/wsdjeg/chat.nvim/commit/a827d8e94f5d63cf149a90e118caf41c8e0b2ec2))
* **formatter:** display tool execution output content ([f757f4c](https://github.com/wsdjeg/chat.nvim/commit/f757f4ce1e970ff23c65a30b85ecb8c970ae2837))
* **formatter:** remove redundant tool output content handling ([1119705](https://github.com/wsdjeg/chat.nvim/commit/1119705d73042d01503c3d452462b07e968b2641))
* **formatter:** remove trailing empty line from user messages ([02eda1f](https://github.com/wsdjeg/chat.nvim/commit/02eda1fcfa8a0ad35a4ab454a9b4f3b1c887e534))
* **formatter:** use nvim_strwidth for proper display width alignment ([ac74e7b](https://github.com/wsdjeg/chat.nvim/commit/ac74e7bfae85a7683fcb4fa51ccbd92cb408153f))
* **integrations:** add error logging for discord typing indicator ([30dbb14](https://github.com/wsdjeg/chat.nvim/commit/30dbb149f8401212fa7f383d7f8bca2f5818b86b))
* **protocol:** correct tool call completion flow ([97da933](https://github.com/wsdjeg/chat.nvim/commit/97da933f7dd0b553d7d311a0d5622e47f019af28))
* **protocol:** handle anthropic tool calls and message formatting ([28a0fae](https://github.com/wsdjeg/chat.nvim/commit/28a0fae18e6780d4ef72135f0df9ba7d50a801b8))
* **protocol:** handle sparse tool index array in Anthropic protocol ([c4d1fb2](https://github.com/wsdjeg/chat.nvim/commit/c4d1fb2315976d5af8bde0fd7205b432d278dea7))
* **providers:** handle tool_call index differences between providers ([dd05b01](https://github.com/wsdjeg/chat.nvim/commit/dd05b015e646c9294cded8c08030a6fb7fe37a5f))
* **providers:** repair corrupted xiaomi.lua syntax ([f790fa5](https://github.com/wsdjeg/chat.nvim/commit/f790fa5c94106ffc234444b87e94c5e8bc60afe8))
* **providers:** use independent api_key for xiaomi_token_plan ([9690c25](https://github.com/wsdjeg/chat.nvim/commit/9690c25cec03aa0da302cb8c324e5a55d4b15057))
* **providers:** use independent api_key for xiaomi_token_plan ([8a8d422](https://github.com/wsdjeg/chat.nvim/commit/8a8d4224992c89ad8c6f0891764ba058c943b9a7))
* remaining absolute links in docs/index.md and docs/usage/index.md ([8441738](https://github.com/wsdjeg/chat.nvim/commit/8441738f7c776089436184ab16254b25203f0461))
* **sessions:** correct cache file deletion on session delete ([cc442e9](https://github.com/wsdjeg/chat.nvim/commit/cc442e98e2f8aeb5f16a5491e8061d42fb1c6c1b))
* **sessions:** correct LuaDoc [@param](https://github.com/param) syntax ([6d4e8a8](https://github.com/wsdjeg/chat.nvim/commit/6d4e8a8976aa0290ea392980882f2563efdf432e))
* **sessions:** restore missing ChatSession type definitions ([dd59d12](https://github.com/wsdjeg/chat.nvim/commit/dd59d12a704695563c15fe53ebac0891f936638f))
* **sessions:** use vim.uv.cwd() for fast event context ([a2f4370](https://github.com/wsdjeg/chat.nvim/commit/a2f43707e64b94de8da72a57eae35a5d26b11e07))
* **test:** add 'noon' to valid time_of_day values ([8e0ac9d](https://github.com/wsdjeg/chat.nvim/commit/8e0ac9d95094c2872669c4435fcf34412fdc1a44))
* **test:** resolve test isolation issues ([ba95553](https://github.com/wsdjeg/chat.nvim/commit/ba955530f7a38ba14686d103e1773b3a215bb28c))
* **tools:** append tool_calls to message in on_progress_tool_call_done ([8f9a713](https://github.com/wsdjeg/chat.nvim/commit/8f9a713f1a50f17e700e99e637c89fa2dde7f48c))
* **tools:** correct read_file scheme structure ([ffae448](https://github.com/wsdjeg/chat.nvim/commit/ffae4482bcc5d0b24fa0b5eef5c1acb378e48afe))
* **tools:** fix UTF-8 string truncation in recall_memory ([0d475bb](https://github.com/wsdjeg/chat.nvim/commit/0d475bb286e48a889e1fdb1bbff52ca30b1770f7))
* **tools:** use proper URL encoding for search queries ([c76d52a](https://github.com/wsdjeg/chat.nvim/commit/c76d52a608ede0edb9eb971cbd2e0062ed1044c7))
* **tools:** validate read_file line boundaries against file length ([f8deec1](https://github.com/wsdjeg/chat.nvim/commit/f8deec11ff599f114a386a9dd2c073492a555535))
* Use direct path concatenation to properly delete session cache file ([cc442e9](https://github.com/wsdjeg/chat.nvim/commit/cc442e98e2f8aeb5f16a5491e8061d42fb1c6c1b))
* use openai protocol for aliyuncs_coding_plan ([4b98e9a](https://github.com/wsdjeg/chat.nvim/commit/4b98e9ae5ce87117865511133485fdf821bf2937))
* **windows:** scroll to bottom on result window open and render ([b7d54ee](https://github.com/wsdjeg/chat.nvim/commit/b7d54ee8b1ec2f0edf3c2b363642147fa3e2e62b))


### Code Refactoring

* **anthropic:** match OpenAI tool call streaming protocol ([3cb717a](https://github.com/wsdjeg/chat.nvim/commit/3cb717a7f5e586936997636d28bb929792971788))
* **api:** remove parameters from POST /session/new endpoint ([ca78ab4](https://github.com/wsdjeg/chat.nvim/commit/ca78ab4d8fbbabd0b75ca58c42aec8c6b1305f90))
* extract is_windows() to util module ([345f681](https://github.com/wsdjeg/chat.nvim/commit/345f681031426fe251d42d4b4098b86b8523d571))
* **find_files:** use util.is_allowed_path for path validation ([4315084](https://github.com/wsdjeg/chat.nvim/commit/4315084d5983ace1842034d550614f1ace8ceacf))
* **integrations:** generalize typing timer for all integrations ([0c2d575](https://github.com/wsdjeg/chat.nvim/commit/0c2d57508e02e9978190dc02d88c82f9c99374fb))
* optimize search_text info function for multi-line display ([b982a37](https://github.com/wsdjeg/chat.nvim/commit/b982a3705cbb4d72f6f4249b9d469491d92c2970))
* **protocol/anthropic:** remove unused message_buffers ([9d4d99a](https://github.com/wsdjeg/chat.nvim/commit/9d4d99a6eb4ee7ea96b5296e24673a92dd8ab853))
* **protocol:** reduce log noise in anthropic handler ([61f219b](https://github.com/wsdjeg/chat.nvim/commit/61f219ba927f7060228d2962e48d0b39c895aa9a))
* **protocol:** reduce log noise in openai handler ([b3f5d0d](https://github.com/wsdjeg/chat.nvim/commit/b3f5d0dd093b714adcb49657c557658189b06de7))
* **protocol:** remove tool_use_buffers from anthropic protocol ([2ef1d83](https://github.com/wsdjeg/chat.nvim/commit/2ef1d8327c1d25c92b96883687bb21da95a8e49f))
* **providers:** update xiaomi_token_plan available models ([3e353fd](https://github.com/wsdjeg/chat.nvim/commit/3e353fd9f0462657a318839ac8893e753fdeed69))
* **queue:** use vim.uv.timer instead of vim.fn.timer_start ([3f195c0](https://github.com/wsdjeg/chat.nvim/commit/3f195c0f87af9528b11f12a0638343c5ddc24490))
* **sessions:** split sessions.lua into modular components ([e8a9f2a](https://github.com/wsdjeg/chat.nvim/commit/e8a9f2a504eeedcbbb5e8d8e4288e5dbca6e5234))
* **tools:** extract path validation to util.is_allowed_path ([c50b209](https://github.com/wsdjeg/chat.nvim/commit/c50b209ae2f6be896058e4a185750cb56ceb9e90))
* **tools:** make filepath required in lsp_diagnostics ([bc7ca40](https://github.com/wsdjeg/chat.nvim/commit/bc7ca40ecf9ed34aa21dd7fb6f179b9e97d98dca))
* **tools:** remove redundant starts_with compatibility function ([b53c4b5](https://github.com/wsdjeg/chat.nvim/commit/b53c4b5371c974f10c0a7e9cb8f55940c212606b))
* **tools:** use util.is_allowed_path in git_branch ([8ccccf4](https://github.com/wsdjeg/chat.nvim/commit/8ccccf4a9386de567bf13cdbe3e134b2bac6f35d))
* **windows:** make result buffer non-modifiable by default ([c465e15](https://github.com/wsdjeg/chat.nvim/commit/c465e1554fa13a9076f41f022c2b79746b2658ca))
* **windows:** make winhighlight configurable and remove dead code ([ec3f083](https://github.com/wsdjeg/chat.nvim/commit/ec3f0838e661c71937e7876b9353d4e050316dbc))
* **windows:** split windows.lua into modular components ([2d911c6](https://github.com/wsdjeg/chat.nvim/commit/2d911c6904ff571b2e5be6ff3e63b961a915434c))


### Documentation

* add core development workflow and file repair rules to AGENTS.md ([a95b9ea](https://github.com/wsdjeg/chat.nvim/commit/a95b9ea64dcf8e136ddf71c9ae11f481ea5ee03d))
* add Ctrl-D keybinding documentation ([1cc58ae](https://github.com/wsdjeg/chat.nvim/commit/1cc58aedaa9781ae122e204014d114fd8d92df16))
* add forbidden files rule for CHANGELOG.md ([37b595a](https://github.com/wsdjeg/chat.nvim/commit/37b595ac14890f1f89d00dad022ac48e624a0d58))
* **agents:** add rule for sequential tool calls ([114c955](https://github.com/wsdjeg/chat.nvim/commit/114c955d1593888548a3f404c768520752fb98e7))
* **api:** add Building Applications section with Nova example ([4b43a2e](https://github.com/wsdjeg/chat.nvim/commit/4b43a2e2750bfb6ce9ea4f5bd89684b649236b60))
* **api:** add message fields and order documentation for GET /messages ([7cc82eb](https://github.com/wsdjeg/chat.nvim/commit/7cc82eb07c069925dda68ca59bdee9e14af29030))
* fix duplicate rows in HTTP API endpoint table ([f5eea14](https://github.com/wsdjeg/chat.nvim/commit/f5eea14d67fc000722737ac608b14001d7a51805))
* fix navigation structure ([4033b05](https://github.com/wsdjeg/chat.nvim/commit/4033b058808e84f83b1d23ef50c8ffb033bb2718))
* fix relative links in docs directory ([387a389](https://github.com/wsdjeg/chat.nvim/commit/387a3899f3caed5827f9805ba94fed55101f8a16))
* fix remaining absolute links in mcp.md, memory.md and tools/index.md" ([8ab3597](https://github.com/wsdjeg/chat.nvim/commit/8ab3597ab71b2d8f5516a2a1d1742867ab405cce))
* fix usage navigation structure ([45e8fa7](https://github.com/wsdjeg/chat.nvim/commit/45e8fa7b2aae609a1495e83199dcf2e01e5829d3))
* format HTTP API tables and remove duplicate endpoint ([6736e5b](https://github.com/wsdjeg/chat.nvim/commit/6736e5b63ce840c2fbb8f9fafa79b5ae92a31045))
* format page head ([7ec1a76](https://github.com/wsdjeg/chat.nvim/commit/7ec1a768816864452a4727ecd768f61a976920ef))
* **integrations:** fix duplicate Next Steps section ([132507c](https://github.com/wsdjeg/chat.nvim/commit/132507c54007daa995f03c351422feb6fe73ddca))
* move all tools to sub dir ([522d6d4](https://github.com/wsdjeg/chat.nvim/commit/522d6d4837bceca7a5c1dd08800de1e721f1bdcd))
* move find_files to sud directory ([6fe412b](https://github.com/wsdjeg/chat.nvim/commit/6fe412b24a268789ccddeeb879255100d31253ca))
* move read_file to sub directory ([e606c01](https://github.com/wsdjeg/chat.nvim/commit/e606c01e09fb1ce01c4048727b4335a9cb143abe))
* move to top nav_order ([d258630](https://github.com/wsdjeg/chat.nvim/commit/d258630706fde846c15ac9a84c77db1003c1f36a))
* **read_file:** add output format documentation ([0ab79c3](https://github.com/wsdjeg/chat.nvim/commit/0ab79c3c1daa3f133b1a192a1d394f70f0faa8b5))
* remove using-chat-nvim ([a6c8e70](https://github.com/wsdjeg/chat.nvim/commit/a6c8e70e90e9d28bfe4d03f58d30753dabf9ba7a))
* reorganize documentation structure ([28ea9dd](https://github.com/wsdjeg/chat.nvim/commit/28ea9dd03f5b0ab674683c8b9a57f7f9ede8e7e7))
* restructure documentation for cleaner URLs ([b9a9250](https://github.com/wsdjeg/chat.nvim/commit/b9a9250c3a76cdb1c5db5ed504b23a35e9c51402))
* **sessions:** add LuaDoc annotations to session functions ([53fd328](https://github.com/wsdjeg/chat.nvim/commit/53fd32823150966b2936ca1f045fb885b8b38bbb))
* switch back to 1cc58ae ([d21ca18](https://github.com/wsdjeg/chat.nvim/commit/d21ca18fdb7a95908420f9cad2b3f507b02fac6f))
* **tools:** add documentation for git and make tools ([5d80593](https://github.com/wsdjeg/chat.nvim/commit/5d80593768397db2311eaa04a6c4a6cd6b7ee890))
* **tools:** clarify git_add multiple files format ([0822e5c](https://github.com/wsdjeg/chat.nvim/commit/0822e5c70f45a31dc1dba02d862cfe2cce4bd813))
* **tools:** remove duplicate entries from tools table ([f7b5ac7](https://github.com/wsdjeg/chat.nvim/commit/f7b5ac7c4810b96d6795c7d5b36fcb55fd761f36))
* update documentation link to Usage ([8012546](https://github.com/wsdjeg/chat.nvim/commit/8012546476d7e11da1603adb00ff2e132d93fa92))
* update HTTP API /sessions endpoint documentation ([7385ec2](https://github.com/wsdjeg/chat.nvim/commit/7385ec24bca2857509d6921315b3f5af0499711b))


### Tests

* download job.nvim and luaunit as test dependencies ([4d9f7c6](https://github.com/wsdjeg/chat.nvim/commit/4d9f7c6b8e2dc3e5feb87be5bfdd60d8a9e6ccd3))
* **http:** add HTTP API tests ([f97e817](https://github.com/wsdjeg/chat.nvim/commit/f97e817d6ee38928216e8c382c1d8aaaacd49a1e))
* **http:** add PUT endpoint tests for provider and model ([70e59a3](https://github.com/wsdjeg/chat.nvim/commit/70e59a39291bbb13b08b6d0735f9905e22d682fa))
* **tools:** add comprehensive boundary and edge case tests for write_file ([e385908](https://github.com/wsdjeg/chat.nvim/commit/e385908f0c322c9cfcea19dc930d7288c2ddb8ff))

## [1.5.0](https://github.com/wsdjeg/chat.nvim/compare/v1.4.0...v1.5.0) (2026-04-07)


### Features

* add `/list` command ([370216b](https://github.com/wsdjeg/chat.nvim/commit/370216b8f8f0f56713c41f6b1b663fdd7f5f9238))
* add `git_log` tool ([2e7bdef](https://github.com/wsdjeg/chat.nvim/commit/2e7bdef9b94b2a537b1cad8f8cc825fa4ee7818f))
* add `git_remote` tool ([41da42c](https://github.com/wsdjeg/chat.nvim/commit/41da42c140fa71baf8d3318d325a8beeda1ba67a))
* add `git_show` tool ([99e4b75](https://github.com/wsdjeg/chat.nvim/commit/99e4b75d3c3d0c03605ebedef2468cf2c5a288a8))
* add `git_status` tool ([124471c](https://github.com/wsdjeg/chat.nvim/commit/124471cb46b1c9f27858d04596661a5614ad594a))
* add aliyuncs provider ([323dd1c](https://github.com/wsdjeg/chat.nvim/commit/323dd1c80ce2f8edffc37db7f92997cb0b5787e2))
* add async tool execution support ([202764e](https://github.com/wsdjeg/chat.nvim/commit/202764eff6f86b986045f8e64e2c122581230432))
* add baidu provider ([3d6f33a](https://github.com/wsdjeg/chat.nvim/commit/3d6f33a6e1b900ce3e1e08d6e7ad504b9f46a8ac))
* add context window truncation ([3db3a25](https://github.com/wsdjeg/chat.nvim/commit/3db3a25a086e3ac6d34ec129ab323638b6ccd06d))
* add git_add and git_commit tools ([5419dc0](https://github.com/wsdjeg/chat.nvim/commit/5419dc0013273ddf1341e127cfcedb2df11443ff))
* add git_branch tool for branch management ([a872628](https://github.com/wsdjeg/chat.nvim/commit/a8726285b07693b5a5693a4a61ced5592352b74d))
* add git_checkout tool for branch switching and file restore ([ae01af7](https://github.com/wsdjeg/chat.nvim/commit/ae01af7a915ab5606bb77ea2ca8c4fd77ddf3e08))
* add git_config tool ([45c0bbc](https://github.com/wsdjeg/chat.nvim/commit/45c0bbc61b0568dd77da1ca8a4a6f79e497b61e5))
* add git_fetch tool ([4518d60](https://github.com/wsdjeg/chat.nvim/commit/4518d6033011582191de97546523c4665e78b2bb))
* add git_merge tool ([8e09c30](https://github.com/wsdjeg/chat.nvim/commit/8e09c305864dd50b78ae92360ec21fef6ec04831))
* add git_pull tool for pulling remote changes ([f66ce0a](https://github.com/wsdjeg/chat.nvim/commit/f66ce0a87aced9330c9a873f702808b100e20bac))
* add git_push tool ([e78ae39](https://github.com/wsdjeg/chat.nvim/commit/e78ae391ff69fe27b51649a4c4997ce73cef9fb7))
* add git_reset tool ([5ffabff](https://github.com/wsdjeg/chat.nvim/commit/5ffabffc827077a62edb85968156322313a1ebfb))
* add git_stash tool ([858a1cb](https://github.com/wsdjeg/chat.nvim/commit/858a1cb25e920b668f20b4c4994107212fe1eaf5))
* add git_tag tool ([cedd504](https://github.com/wsdjeg/chat.nvim/commit/cedd504303e0db126b49f0cf5c38455635447e9b))
* add highlights config ([305e709](https://github.com/wsdjeg/chat.nvim/commit/305e7097381651152f7a8c2697209bf7caabc413))
* add lazy iterator for session cache ([d32109b](https://github.com/wsdjeg/chat.nvim/commit/d32109bba52adb8cfa7d5aeac8e35f0e394c8938))
* add make tool ([597a796](https://github.com/wsdjeg/chat.nvim/commit/597a7968ef9340009e714acfa08cf1ce248c748e))
* add max_results to find_files tool ([e13cddb](https://github.com/wsdjeg/chat.nvim/commit/e13cddb36247d91622dc3ce9835921539abbd170))
* add MCP (Model Context Protocol) support ([27e4abb](https://github.com/wsdjeg/chat.nvim/commit/27e4abb80708c0f4dc765b4a4301d5daacb327b9))
* add slack support ([ba3bb71](https://github.com/wsdjeg/chat.nvim/commit/ba3bb719aea2fb02bbd546bf947061843a45aac3))
* add tests and docs for git_add and git_commit tools ([4da0e46](https://github.com/wsdjeg/chat.nvim/commit/4da0e46a702d4a3b5e38f29ae10336b8caa05d82))
* add title icons ([bc25636](https://github.com/wsdjeg/chat.nvim/commit/bc25636a288fe792af228867a532d37ccbf99af5))
* add transport support and mcp commands ([0608d2e](https://github.com/wsdjeg/chat.nvim/commit/0608d2ed01d546bfb1a67ea3892f8448046b6a2a))
* add weixin support ([5336f42](https://github.com/wsdjeg/chat.nvim/commit/5336f42e61c21f9f3eb9bdfb11457a25b424dbba))
* add write_file tool ([6e5d11c](https://github.com/wsdjeg/chat.nvim/commit/6e5d11cd1e84c36561ac8a6c61dc83f4add294b4))
* display total tokens on title ([434e4e7](https://github.com/wsdjeg/chat.nvim/commit/434e4e7afc1d307d8aca1b4914f07ee74ef491cb))
* **fetch_web:** migrate to async job.nvim ([b7b8cb3](https://github.com/wsdjeg/chat.nvim/commit/b7b8cb3f49b50ef4bf6caff200585669bd5c7836))
* improve token statistics display ([d4a3326](https://github.com/wsdjeg/chat.nvim/commit/d4a3326c5f514dff344481f8f22fa1357b020d45))
* **integrations:** add /status command for session info ([ced0fac](https://github.com/wsdjeg/chat.nvim/commit/ced0fac2a70d42be303682cc414f6fe8c0d4cf33))
* **integrations:** enhance session management commands ([f5e9f50](https://github.com/wsdjeg/chat.nvim/commit/f5e9f50289dcda16045cfa6a0f04473a8485f010))
* make search_text async with JSON output ([50f12b4](https://github.com/wsdjeg/chat.nvim/commit/50f12b4096f5eae4a52fb08d6edeb4a760ba9795))
* show cached tokens in usage stats ([727995a](https://github.com/wsdjeg/chat.nvim/commit/727995a05ae113d5aa48111685a0996af4a21992))
* support async mcp request and tool ([50f651b](https://github.com/wsdjeg/chat.nvim/commit/50f651b2968c845280072854f4e87c5cf8cf7074))
* support integrations send_typing ([ab7081f](https://github.com/wsdjeg/chat.nvim/commit/ab7081ffe78da9535eb300fed370351bb49a4ed5))
* switch to job module and handle job.env ([119d6bd](https://github.com/wsdjeg/chat.nvim/commit/119d6bd5a63a87419d2a8cb3712e18fbf42d7819))
* use ripgrep for `find_files` tool ([7401962](https://github.com/wsdjeg/chat.nvim/commit/74019629027c02e9769b33cfdb8d71a51626389a))
* **write_file:** add validation and backup features ([e696d4e](https://github.com/wsdjeg/chat.nvim/commit/e696d4e7414586a9b24ef2a28875c6b1ca4b465d))


### Bug Fixes

* add ChatPlan class ([990f919](https://github.com/wsdjeg/chat.nvim/commit/990f919befc4be668942f13f7dc9c103e1379dee))
* add ChatToolsGetHistoryAction class ([bb959d5](https://github.com/wsdjeg/chat.nvim/commit/bb959d5fc8e9b91bcb2bbcfacaeb6c674e32a96f))
* add models to yuanjing provider ([8dcfa29](https://github.com/wsdjeg/chat.nvim/commit/8dcfa2933bffcdbe8f4db419c781875a372d5300))
* add window validity checks before switching ([7634696](https://github.com/wsdjeg/chat.nvim/commit/7634696042e29114897c2bfd1a8e3e896d014758))
* check allowed_path in git status/diff ([402e754](https://github.com/wsdjeg/chat.nvim/commit/402e754fb3ece6dfb34523bb9f18d09fcf794514))
* check allowed_path in git_show ([c3e5170](https://github.com/wsdjeg/chat.nvim/commit/c3e517044e51751636a3da57e857769d208a0835))
* check new line in tools.info ([d0d1e4a](https://github.com/wsdjeg/chat.nvim/commit/d0d1e4af4f46c636d6ec5eb6751d14fd9baab425))
* check server before register tools ([8f8c7a0](https://github.com/wsdjeg/chat.nvim/commit/8f8c7a0728bd9f808a4f04b564d2d0c751ae3227))
* clear child processes ([5b3e3bb](https://github.com/wsdjeg/chat.nvim/commit/5b3e3bb67a22c648e5e32a4dbf55b18d7703e67a))
* correct help file formatting for 78-char width alignment ([3c9760a](https://github.com/wsdjeg/chat.nvim/commit/3c9760a89fed254259702767384d7acb22406c96))
* correct the format_number function with G unit ([bfdb3cf](https://github.com/wsdjeg/chat.nvim/commit/bfdb3cfdcf83daf3ec5ed94bbca7b696ece87c11))
* display plan action ([6717516](https://github.com/wsdjeg/chat.nvim/commit/6717516757046cacf594613c8fb21f6eafd14a69))
* fix ChatToolContext field ([c4fd94f](https://github.com/wsdjeg/chat.nvim/commit/c4fd94f44f999163eb7dab8c3e815b44d9ab98dd))
* fix lsp warnings ([af29f97](https://github.com/wsdjeg/chat.nvim/commit/af29f970f915f0273cc54fc44f0e735f23e3ccf4))
* fix message handle ([245f44e](https://github.com/wsdjeg/chat.nvim/commit/245f44eaae251384e5cd6132748d2ac59a174f1b))
* fix several MCP transport and parsing bugs ([7bdbfa2](https://github.com/wsdjeg/chat.nvim/commit/7bdbfa2c6d27930099159f7a38adbe3ccbb8c33b))
* fix syntax error in git_branch ([8fb3fb2](https://github.com/wsdjeg/chat.nvim/commit/8fb3fb2d8f383411b05783f13cee0180c257843e))
* fix tool info ([b74d132](https://github.com/wsdjeg/chat.nvim/commit/b74d132a4c71ebf8172ac457c4fca6cab4d4bf0e))
* handle `/session` without argument ([b783785](https://github.com/wsdjeg/chat.nvim/commit/b7837856f5303466eef71f94d0c7452943950d8d))
* handle API errors & improve jobid validation ([be434f0](https://github.com/wsdjeg/chat.nvim/commit/be434f06d66850b30067a0ad5bce2c6847c75064))
* handle git global config error ([b85a5f6](https://github.com/wsdjeg/chat.nvim/commit/b85a5f6d20bda38794176095a8388b49e6461c1a))
* handle rg exit code = 1 ([734dc8b](https://github.com/wsdjeg/chat.nvim/commit/734dc8b0d0d9ed84b4e90754d4e3baf54a4395d3))
* handle tool_call_error ([b17aa9f](https://github.com/wsdjeg/chat.nvim/commit/b17aa9fc9a69a890c424f18db1fccf1b4a116f32))
* handle yuanjing chunk.code and chunk.msg ([764b464](https://github.com/wsdjeg/chat.nvim/commit/764b4646bf35d63ade37f125929444afd6346dc4))
* improve find_files directory ([853d63a](https://github.com/wsdjeg/chat.nvim/commit/853d63a1e1117337e67f98c2ec2bf1b3a56833a0))
* improve git tools for CI ([68d49c8](https://github.com/wsdjeg/chat.nvim/commit/68d49c819aa86b00984151ff78629ebacff2784d))
* install dependencies in github action ([7f141a5](https://github.com/wsdjeg/chat.nvim/commit/7f141a5731ff1dde12f92516d522857d2171bd3e))
* **integrations:** clear session value when session is deleted ([4ed7e9d](https://github.com/wsdjeg/chat.nvim/commit/4ed7e9d80e4f3b5cb6b9eac8ec4590ffe1ac1d71))
* Lua syntax error in git_stash_spec and update test documentation ([3c1e120](https://github.com/wsdjeg/chat.nvim/commit/3c1e120319dabe4ca3388eda07c773a6527cbc03))
* **picker:** skip empty lines when getting chat title ([3f96f8a](https://github.com/wsdjeg/chat.nvim/commit/3f96f8aa73a8c8f6f276d57680a8e7089b0aec5a))
* redraw_title after setup bridge ([c4ad197](https://github.com/wsdjeg/chat.nvim/commit/c4ad197fe934c0427a8c59527590fbff38e9de8e))
* remove unused requestObj ([879479d](https://github.com/wsdjeg/chat.nvim/commit/879479dd98d8846b9f88e75ccbf50d30820d8750))
* remove weixin state log ([a720370](https://github.com/wsdjeg/chat.nvim/commit/a720370a7f1bef4f4fcd263b076e20d7715a1a28))
* **sessions:** use --data-binary for paste.rs ([7ca0dd5](https://github.com/wsdjeg/chat.nvim/commit/7ca0dd589a4e11a833abf0afca573f421cbe9cb7))
* setup_highlights after changing colorscheme ([35e2ff5](https://github.com/wsdjeg/chat.nvim/commit/35e2ff51903225b3908fe3c8d92da3371992b55c))
* skip already running log ([31dd370](https://github.com/wsdjeg/chat.nvim/commit/31dd370a822e022269dbf8e67288213ff9b9feed))
* skip empty tool_call name ([7e1ffb4](https://github.com/wsdjeg/chat.nvim/commit/7e1ffb4bb0a7e846e9eac9ce3ba1253e5ab7ddeb))
* **tools:** add validation for tool module loading ([ed0f79a](https://github.com/wsdjeg/chat.nvim/commit/ed0f79a9fbde0c1407a4faa051b828fa174ede7f))
* trigger callback(nil) on exit ([d5aa561](https://github.com/wsdjeg/chat.nvim/commit/d5aa56116079e4f9ca9c38ff43bb13b123fb279e))
* use enable_thinking option for aliyuncs ([c0dbdf0](https://github.com/wsdjeg/chat.nvim/commit/c0dbdf0fae536a1de23dee252eeba1e5928a06dd))
* use executable() for tool availability checks ([11aef4f](https://github.com/wsdjeg/chat.nvim/commit/11aef4f19a5806b42aaaed3ba268e24e0814f496))
* use global var in test ([683991d](https://github.com/wsdjeg/chat.nvim/commit/683991da708009d39a1a65ec764a9f3b3371036d))
* use job for baidu provider ([848bd8b](https://github.com/wsdjeg/chat.nvim/commit/848bd8b458c4d4e8f608c66dc7c7edf8e15af258))


### Code Refactoring

* **AGENTS:** improve file modification rules ([a192ba2](https://github.com/wsdjeg/chat.nvim/commit/a192ba2a13c2724987e60f55809b68d000392cde))
* improve integrations module ([fc56bc4](https://github.com/wsdjeg/chat.nvim/commit/fc56bc41ac990ffba2fd5f518960809e18944407))
* improve tool parameter validation and error handling ([0980e5e](https://github.com/wsdjeg/chat.nvim/commit/0980e5ec0eed2f7e7f6e113539efe3f9b837525c))
* rename FILE parameter to PATTERN in test runner ([4a0dfb1](https://github.com/wsdjeg/chat.nvim/commit/4a0dfb16089b14ed703c55bae1809268cee38296))
* **test:** split tools_spec.lua into separate test files ([da16c2b](https://github.com/wsdjeg/chat.nvim/commit/da16c2b50f70ab0e08e9dd9d74c5e90fecf547ef))
* **tools:** remove unused config require from 5 tool files ([1411d5b](https://github.com/wsdjeg/chat.nvim/commit/1411d5bfdba2b59200c9f19e60cfcf98983fc57a))


### Documentation

* add commit style guide to AGENTS.md ([177104e](https://github.com/wsdjeg/chat.nvim/commit/177104e405c4f2e303cd5a823be57369c6ded5ea))
* add git_show and git_branch to README, add documentation update guide to AGENTS.md ([61599c3](https://github.com/wsdjeg/chat.nvim/commit/61599c3763972889373953fba675a66f301df779))
* complete website documentation structure ([667ba6c](https://github.com/wsdjeg/chat.nvim/commit/667ba6cfb4dd6e33ae15180771e16dae3c1c47f6))
* init website ([5188435](https://github.com/wsdjeg/chat.nvim/commit/5188435ddaaa799cb4dd8cfb85f18a6b733039ee))
* remove contribution img ([98ea18e](https://github.com/wsdjeg/chat.nvim/commit/98ea18ebe01baa42aa1d878416ebce6222211180))
* remove extra title ([769c285](https://github.com/wsdjeg/chat.nvim/commit/769c285fa9166702f9669b2fb403775fdae25af5))
* simplify README and link to website ([e2fa562](https://github.com/wsdjeg/chat.nvim/commit/e2fa562f0aa218714c796e7fdbab42e0d2b6a863))
* simplify README style ([4c68c02](https://github.com/wsdjeg/chat.nvim/commit/4c68c02191c1c75a02303b9b283c624be5e45751))
* update chat.txt based on README.md ([c854e23](https://github.com/wsdjeg/chat.nvim/commit/c854e235b4e8f2117ccf23693da780c8073500fc))
* update docs for git show/status ([52a2a24](https://github.com/wsdjeg/chat.nvim/commit/52a2a2474ef3e698e6939734e0b38172882c3613))
* update readme ([0d6c098](https://github.com/wsdjeg/chat.nvim/commit/0d6c098a886b7fc6420d82dc04daef802c797a84))
* update readme links ([cdb5aea](https://github.com/wsdjeg/chat.nvim/commit/cdb5aeab544edea71cef233d4de546f453fb59f6))


### Tests

* add test files for 6 git tools ([4db6494](https://github.com/wsdjeg/chat.nvim/commit/4db64943463f0c68f6af83914bff69746724519a))
* **plan:** fix TestPlan declaration ([b48c223](https://github.com/wsdjeg/chat.nvim/commit/b48c223ea0e755a8d87fda1b51f878fd105dff7f))


### Security Fixes

* add path validation for read_file and write_file ([b1d7fca](https://github.com/wsdjeg/chat.nvim/commit/b1d7fca70306480200b8360e417e4ede7bfcb224))

## [1.4.0](https://github.com/wsdjeg/chat.nvim/compare/v1.3.0...v1.4.0) (2026-03-13)


### Features

* add `:Chat preview` & `ctrl-o` for picker ([d0be66c](https://github.com/wsdjeg/chat.nvim/commit/d0be66c138acd9adc3bd5dc935a7cc5abdcf2ea6))
* add `:Chat save/share/load` ([b956f61](https://github.com/wsdjeg/chat.nvim/commit/b956f615d8b1d24b5758093ca9eceb7114d710ff))
* add anthropic protocol and provider ([046a591](https://github.com/wsdjeg/chat.nvim/commit/046a591cf2a6fa139e61f3965779fcd31a932a9e))
* add chat_integrations picker source ([809b67e](https://github.com/wsdjeg/chat.nvim/commit/809b67e2bf11767d01b638951c41961beb60acea))
* add dingtalk integration ([e4fd244](https://github.com/wsdjeg/chat.nvim/commit/e4fd244635088ebc8c68a2b002be9347ad834d1d))
* add discord integration ([209a764](https://github.com/wsdjeg/chat.nvim/commit/209a764c6fddd0d40fe85effd55fb022f8c52029))
* add gemini protocol and provider ([89d2fbb](https://github.com/wsdjeg/chat.nvim/commit/89d2fbbd8d932e4d9c78b70614e31a80c92f9556))
* add highlights to chat_integrations source ([e7f9105](https://github.com/wsdjeg/chat.nvim/commit/e7f910513e62ed7f0dc68a779b43ed0f3db12344))
* add lark integration ([1ba2432](https://github.com/wsdjeg/chat.nvim/commit/1ba243260d8f977eac1990ee17c3fb0bbd0075fa))
* add ollama provider ([0e82ca7](https://github.com/wsdjeg/chat.nvim/commit/0e82ca7d360badbab0356cf9feedefa0ac6e6e21))
* add telegram integration ([db4eb42](https://github.com/wsdjeg/chat.nvim/commit/db4eb42ad4333d1ed10538e0ed1296043a81ef18))
* add wecom integration ([e2c5e6b](https://github.com/wsdjeg/chat.nvim/commit/e2c5e6bcd30fd5059a93073bf47399923ebe6cdc))
* complete integrations after `:Chat bridge` ([904b2ab](https://github.com/wsdjeg/chat.nvim/commit/904b2abae9b42cc8cafcf12a8bbeaafc26aed2fa))
* display integrations on input window ([ba33990](https://github.com/wsdjeg/chat.nvim/commit/ba339905ad04e12c56dcc9b7024b5f2b079502ff))
* enhance HTML preview with code block ([a6444a2](https://github.com/wsdjeg/chat.nvim/commit/a6444a261cbdbe6f93a9f9affa5c8c3021f3b24b))
* generate gemini model list from api ([0444f1a](https://github.com/wsdjeg/chat.nvim/commit/0444f1a82ab80b8f0110ebafd41e6f737a3ff5d6))
* **lark:** add time-based message filtering ([4d6a168](https://github.com/wsdjeg/chat.nvim/commit/4d6a1688c564c1b30d5a389592315c6e94e2c589))
* **queue:** add on-demand timer management ([07d2913](https://github.com/wsdjeg/chat.nvim/commit/07d2913c34f77b9046731a0257a5d5fec04847e0))


### Bug Fixes

* add lsp annotation for local values ([cd59747](https://github.com/wsdjeg/chat.nvim/commit/cd59747de030569078bae898be903f7761f3165c))
* check session exists ([49ef4b4](https://github.com/wsdjeg/chat.nvim/commit/49ef4b492aad041c545e9cbf6be8ef2d76378c3b))
* clear lsp warnings ([c2daf15](https://github.com/wsdjeg/chat.nvim/commit/c2daf15f87cd33e416c2e4adc189ca1bd3930f88))
* disconnect integrations when delete session ([07f560a](https://github.com/wsdjeg/chat.nvim/commit/07f560a7f864c361782b920beed35195e0f2d82d))
* fix lark base url ([ed5e0bd](https://github.com/wsdjeg/chat.nvim/commit/ed5e0bd6408651bc1a8fa1dfaaefa1d1d39d08c4))
* fix tbl_every function ([a034a4b](https://github.com/wsdjeg/chat.nvim/commit/a034a4b5cc6fc4d9ac1f30f6b1534adf5e43a951))
* handle error message ([9dae9e7](https://github.com/wsdjeg/chat.nvim/commit/9dae9e770e973592c6b5e821d34852802adc1f18))
* handle integrations messages ([6151be2](https://github.com/wsdjeg/chat.nvim/commit/6151be22e50abd1b3292be00aace233b59260cf2))
* handle message for all integrations ([d2acb71](https://github.com/wsdjeg/chat.nvim/commit/d2acb71b8d0a4394b5b4ce600a577699116a0b8b))
* handle newline in message.error ([26ff03c](https://github.com/wsdjeg/chat.nvim/commit/26ff03cc30f0f860cb10f46deaf298f3927836c8))
* handle share http code ([4b4ca2e](https://github.com/wsdjeg/chat.nvim/commit/4b4ca2eed87e935fac605957ec4a65702a9f0d59))
* **lark:** only handle messages for bot ([3cf0f8b](https://github.com/wsdjeg/chat.nvim/commit/3cf0f8b89beb7618b544a7b54bb0cbf88f3bd24b))
* remove curl exit code ([29a695d](https://github.com/wsdjeg/chat.nvim/commit/29a695d1bacf306c9c194b1377d3e94994b57ffa))
* simplify get_current_session ([dab80d7](https://github.com/wsdjeg/chat.nvim/commit/dab80d7aac5f841fce0493571a0232b0f88f2b8a))
* use bracket notation for Lua reserved keyword ([d420f39](https://github.com/wsdjeg/chat.nvim/commit/d420f3913fa14d66c6b301ff321ac007d2178db2))
* use raw stdout in fetch_messages of lark ([6c20aa7](https://github.com/wsdjeg/chat.nvim/commit/6c20aa76e4f949de5ece7f0a914d4917aadcfc28))

## [1.3.0](https://github.com/wsdjeg/chat.nvim/compare/v1.2.0...v1.3.0) (2026-03-02)


### Features

* add `cherryin` provider ([aad621c](https://github.com/wsdjeg/chat.nvim/commit/aad621c3732062438ff3c642e3c7425eda829c49))
* add auto_scroll option ([6850de4](https://github.com/wsdjeg/chat.nvim/commit/6850de4b7f499101b5d142229685ac53a14cb3d2))
* add fetch_web tool ([46a361c](https://github.com/wsdjeg/chat.nvim/commit/46a361c65f4483e7a5ae2b5d8fb6cb1e1bfa3d2c))
* Add function support for system_prompt ([627f4b9](https://github.com/wsdjeg/chat.nvim/commit/627f4b9753f251d4a60a86ff538b34239a16b2f6))
* add GET /sessions endpoint for getting IDs ([9e7fdc9](https://github.com/wsdjeg/chat.nvim/commit/9e7fdc98b36b2c98a9671fa24be22b1d17e41ccc))
* add glm modules to qwen provider ([e738407](https://github.com/wsdjeg/chat.nvim/commit/e7384073d4621ca675d3f20025fa6eb3602bf24c))
* add http server for external chat apps ([6507916](https://github.com/wsdjeg/chat.nvim/commit/6507916084274ab6a9df668a9ecf3a1fd431082e))
* add longcat provider ([6d48980](https://github.com/wsdjeg/chat.nvim/commit/6d489808c487503cad8cdc5eda5f6c8790fbd68f))
* add new memory system ([9565f21](https://github.com/wsdjeg/chat.nvim/commit/9565f21f02f1f7922fd57dc9808f75ca8795d100))
* add plan tool ([ec42365](https://github.com/wsdjeg/chat.nvim/commit/ec42365e47296c42ef322b0fe21d68e95b058fb6))
* add web_search tool ([20dc103](https://github.com/wsdjeg/chat.nvim/commit/20dc103131b669b865245d832ba0b56f4a063b61))
* add yuanjing AI provider ([6c75f7b](https://github.com/wsdjeg/chat.nvim/commit/6c75f7b1fdcd3af88fd61fb5df90f206d157d2e3))
* list all aliyuncs's models ([ad46a62](https://github.com/wsdjeg/chat.nvim/commit/ad46a62c2412fd5961196db6ad0a7f4005afa5dd))
* load all models asynchronously ([975dca3](https://github.com/wsdjeg/chat.nvim/commit/975dca37efd2c551f9f8600f193e9c1d9c095d99))
* support [@set](https://github.com/set)_prompt tool ([1ff7a45](https://github.com/wsdjeg/chat.nvim/commit/1ff7a45a2cd59134e2439f7cd9be4af7c227ba3c))
* support fetch models asynchronously ([29680ad](https://github.com/wsdjeg/chat.nvim/commit/29680adee397aa1ecef43234ad0228cca6881b9e))
* support google search engine ([8f7b56f](https://github.com/wsdjeg/chat.nvim/commit/8f7b56f0baffbf34ac76ac2c412e53e8ffa55569))
* support SerpAPI search engine ([08d8e43](https://github.com/wsdjeg/chat.nvim/commit/08d8e4334116ebd64769bec97ddc32dbc1da7c4c))
* support system prompt ([e3332b1](https://github.com/wsdjeg/chat.nvim/commit/e3332b102ca958495fe9644d53b6e0442f0966fc))
* **tools:** add git diff tool for chat.nvim ([5c22ce0](https://github.com/wsdjeg/chat.nvim/commit/5c22ce0d9cfba09b90b97401efd1d2370855dbe2))


### Bug Fixes

* check if cache object is vim.NIL ([a2cb555](https://github.com/wsdjeg/chat.nvim/commit/a2cb55508a2e93773fca0e5a4990139fc67cf19d))
* check session exists before send message ([69fda8e](https://github.com/wsdjeg/chat.nvim/commit/69fda8e8066b727241e07b9b84d9dd681e026494))
* check tool call arguments ([87466f8](https://github.com/wsdjeg/chat.nvim/commit/87466f8ca325fcc631e89dc0288b2410473f901d))
* clear api and disable http server by default ([f188b13](https://github.com/wsdjeg/chat.nvim/commit/f188b1391abeaab1dad761b6b3b3a2c556b0d9d3))
* complete chat argument && normalize path ([29a193e](https://github.com/wsdjeg/chat.nvim/commit/29a193e5e304c0addae3520ba673541a2b4ed7a5))
* disable list option in windows ([b2cf372](https://github.com/wsdjeg/chat.nvim/commit/b2cf372e9d266875577aeffde3b72a7b20f2299b))
* do not send allowed_path info to llm ([ed6db94](https://github.com/wsdjeg/chat.nvim/commit/ed6db9452669ff40397372a56a69a617ffafc243))
* enable long_term memory by default ([f4837d7](https://github.com/wsdjeg/chat.nvim/commit/f4837d7862993a663c24882369d65b92d097a644))
* fix long_term_memories filter ([24c07a0](https://github.com/wsdjeg/chat.nvim/commit/24c07a0ac4e619e6cd72feac6cc44a46d2225551))
* fix memory priority ([b6d83d2](https://github.com/wsdjeg/chat.nvim/commit/b6d83d23664a46b29a30eed979f21d8cf42f1504))
* fix memory retrieve function ([0e08f22](https://github.com/wsdjeg/chat.nvim/commit/0e08f22fb663276cf3c2de0fb5446d8e3d5f0152))
* fix tool_call arguments buffer ([6f45eb7](https://github.com/wsdjeg/chat.nvim/commit/6f45eb78e01c5425acb17a7495379f68a47a5fbe))
* format stderr and log jobid ([5e221ce](https://github.com/wsdjeg/chat.nvim/commit/5e221ce43cbdd6f531e00d800a8a03394b7718e6))
* handle curl job exit code ([84c9507](https://github.com/wsdjeg/chat.nvim/commit/84c95073ab1161f7ff535b05e808221f2fb84e17))
* handle name in second data ([ce39354](https://github.com/wsdjeg/chat.nvim/commit/ce39354f5cf2cfb457b9469cf5296c5a298b84c0))
* handle no index in tool_call ([22d278f](https://github.com/wsdjeg/chat.nvim/commit/22d278fd35faf9609bff3a5e0af37f82e0fa23f7))
* handle sse error message ([1c9f515](https://github.com/wsdjeg/chat.nvim/commit/1c9f515a0353d6da3486b3f9e9d2acc5438c3233))
* handle sse finish_reason ([ee8ed16](https://github.com/wsdjeg/chat.nvim/commit/ee8ed161a0ae5166371d7f748412dc016db78d14))
* handle stdout/stderr correctly ([2e454b7](https://github.com/wsdjeg/chat.nvim/commit/2e454b7cdc17c2807fe644b75d59a69c071d3248))
* improve on_stdout handle ([b03a04a](https://github.com/wsdjeg/chat.nvim/commit/b03a04ae1f649e2549cdc90b41abec59a491b242))
* include all memories into picker source ([736f2f1](https://github.com/wsdjeg/chat.nvim/commit/736f2f1beb0db6d379c4d34147f6222c23f82f0d))
* make warning msg clearly ([4a35974](https://github.com/wsdjeg/chat.nvim/commit/4a359745bff346d5ce1a1232f911e50c5614715b))
* remove extra space ([3847e3f](https://github.com/wsdjeg/chat.nvim/commit/3847e3f85a3992246ef4e78bb0a7be5f3519448b))
* trigger tool request in exit function ([dbce882](https://github.com/wsdjeg/chat.nvim/commit/dbce88271b2d6c548f2fa211c0bedc405bb23cf2))
* use fs.normalize for search_directory ([4913594](https://github.com/wsdjeg/chat.nvim/commit/49135948d06ceb4585595cd01264947605947b6e))
* use normalize for allowed path checking ([02de25a](https://github.com/wsdjeg/chat.nvim/commit/02de25af1216d37a2b0bf3515ddc05f2b4b02f73))
* use normalize path as default cwd ([01850df](https://github.com/wsdjeg/chat.nvim/commit/01850df508e9fd291aaafab7bd7db8fa814d3236))

## [1.2.0](https://github.com/wsdjeg/chat.nvim/compare/v1.1.0...v1.2.0) (2026-02-17)


### Features

* add `:Chat clear` command ([6aae8b9](https://github.com/wsdjeg/chat.nvim/commit/6aae8b97a07ff4f9982da3708064c8c2a1e211f1))
* add `:Chat delete` command ([332e09c](https://github.com/wsdjeg/chat.nvim/commit/332e09cb3dacfa5784c3be19a342faa8206c7c72))
* add `find_files` tool ([28173d4](https://github.com/wsdjeg/chat.nvim/commit/28173d43ebfce10d985955284da997c80880aa3b))
* add bigmodel provider ([67a2b2a](https://github.com/wsdjeg/chat.nvim/commit/67a2b2a8855233b2c1d40a9b0bf8262a9b4937dd))
* add key-bindings for picker chat ([2c92e59](https://github.com/wsdjeg/chat.nvim/commit/2c92e598c3ef722b7ce59a2cd5ab7de4d3c01179))
* add memory support ([50bf112](https://github.com/wsdjeg/chat.nvim/commit/50bf112bead3f2cc08a34ca24ed2bf3e1457959c))
* add openai support ([10c1f10](https://github.com/wsdjeg/chat.nvim/commit/10c1f1080fa940f86573949c43be9c90c10d7272))
* add progress spinners ([fbfac0e](https://github.com/wsdjeg/chat.nvim/commit/fbfac0e774beb68ff01c2d9cd2116dcfcffa3d61))
* add qwen provider ([cadb33b](https://github.com/wsdjeg/chat.nvim/commit/cadb33bd0de544fa9f4c8480122067198e0ffb4f))
* add search_text tool ([f851fc7](https://github.com/wsdjeg/chat.nvim/commit/f851fc7326b55101ef63d5a8e6e114df7f1ce233))
* add siliconflow provider ([b1d7046](https://github.com/wsdjeg/chat.nvim/commit/b1d70463a9a58ecd7c44cb7ae8b4953243c8b9de))
* add tencent provider ([ce039b1](https://github.com/wsdjeg/chat.nvim/commit/ce039b1627c39e2e0df15bd418de0d5831c798e6))
* add volcengine provider ([097f4c2](https://github.com/wsdjeg/chat.nvim/commit/097f4c2bbde17a30c916b7cd4f875abc6348da5d))
* highlight time as Comment ([2542b95](https://github.com/wsdjeg/chat.nvim/commit/2542b953481d50c9e59bd0d04b08e4716e5bf515))
* improve chat.log module ([13165a9](https://github.com/wsdjeg/chat.nvim/commit/13165a923f55b9df333e80b2c37aa87552e5150d))
* support multiple session requesting ([62eff4c](https://github.com/wsdjeg/chat.nvim/commit/62eff4cb750e0b09e5c8c074beef6a7985c14aa6))
* support read_file range ([f40c31d](https://github.com/wsdjeg/chat.nvim/commit/f40c31d29f3d5fd5571ab6e2b5272f64cc0ad471))
* support session.cwd ([baa42ca](https://github.com/wsdjeg/chat.nvim/commit/baa42ca6b107c57b099bc85f0492836be9aef04d))
* support setting allowed_path to table ([f3ba482](https://github.com/wsdjeg/chat.nvim/commit/f3ba48266a09dc2e30b0663a2d45db7a1137fa22))
* use ctrl-n to create new session ([474ea9f](https://github.com/wsdjeg/chat.nvim/commit/474ea9f8ef0e4498b98eb6c8f4c35f45013548a6))


### Bug Fixes

* add is_thinking flag ([64cd771](https://github.com/wsdjeg/chat.nvim/commit/64cd7710324845e3f7360df5e7cbc711c28cb734))
* add new line before content after reasoning ([181a7d0](https://github.com/wsdjeg/chat.nvim/commit/181a7d080ce5b79027a936cd220642617fbf4c3a))
* always lost last usage ([d9c3cc6](https://github.com/wsdjeg/chat.nvim/commit/d9c3cc6aeae671bd51368619747cef685c2996ba))
* and extra empty line ([00796e3](https://github.com/wsdjeg/chat.nvim/commit/00796e355f2bfeedf9489f5f58765c3423a8afef))
* append failed tool call to message ([75aaea1](https://github.com/wsdjeg/chat.nvim/commit/75aaea1799d5618acd7ceaf2768840174bac50e3))
* check if arguments is vim.NIL ([bc964c6](https://github.com/wsdjeg/chat.nvim/commit/bc964c6946e2636155a7f7d95f650eb411a2291c))
* clear job_tool_calls by id ([dc9347b](https://github.com/wsdjeg/chat.nvim/commit/dc9347bbc3b2e9f9dc25b95a35b9b94e56dd5fbd))
* complete `delete` in cmdline ([1593fff](https://github.com/wsdjeg/chat.nvim/commit/1593fffd3eaaedcff92394de8c4bb04185c1cc5e))
* correct sse handle ([1b39c93](https://github.com/wsdjeg/chat.nvim/commit/1b39c930d88ed904038f7fdd2ed0f038b9d90bf7))
* delete memory when delete session ([b9c4828](https://github.com/wsdjeg/chat.nvim/commit/b9c482804017223535b19c2ea82a1716df323f9c))
* enable number option in result/prompt win ([34bff91](https://github.com/wsdjeg/chat.nvim/commit/34bff9194198aa89e80c4cfc6130637ca3a4c224))
* fix allowed_path checking ([8c1ef83](https://github.com/wsdjeg/chat.nvim/commit/8c1ef8341946246512b2eb8b9b7048e8daece3e3))
* fix chat delete command ([1e14a9e](https://github.com/wsdjeg/chat.nvim/commit/1e14a9e4f26761502655605b033ecd2625b9df15))
* fix error time highlight ([d2fbb57](https://github.com/wsdjeg/chat.nvim/commit/d2fbb5771f4c1a8827d07f6e8b88411027a5c9aa))
* fix json decode error ([51ba050](https://github.com/wsdjeg/chat.nvim/commit/51ba0504f4000a9b338e4669726cceb4e857b627))
* fix list models of moonshot ([9f03b38](https://github.com/wsdjeg/chat.nvim/commit/9f03b38e414e3f976643764d8aabfb27baec05e7))
* fix moonshot support ([5b121b1](https://github.com/wsdjeg/chat.nvim/commit/5b121b1a66c7c5cd51390f9f9f5b37f124dc0962))
* fix multiple tool calls ([a614ec9](https://github.com/wsdjeg/chat.nvim/commit/a614ec9454ea46c84952d7fd0cd47dffc8b69c30))
* fix thinking position ([911c48b](https://github.com/wsdjeg/chat.nvim/commit/911c48b94735b3b613c13e088bff54d80a8df70d))
* fix unknown config ([07bb72f](https://github.com/wsdjeg/chat.nvim/commit/07bb72f8be446efa3c5094dd0486c58af4cd0323))
* fix unknown message ([20a3ef2](https://github.com/wsdjeg/chat.nvim/commit/20a3ef24bbf4e9f8f9db52f141ac9271bdf94c6e))
* fix wrong tokens ([e9bafbc](https://github.com/wsdjeg/chat.nvim/commit/e9bafbca910bbbfdab19a587ab0b99a8bdcf51e1))
* format UI messages ([f0560b2](https://github.com/wsdjeg/chat.nvim/commit/f0560b26d52059f247c5b341813816e8092dbdf9))
* handle content and reasoning_content ([488cb73](https://github.com/wsdjeg/chat.nvim/commit/488cb73dcd9c1bb033872e6a2cdd0e94cb0df4b1))
* improve code in sessions ([c7eb66b](https://github.com/wsdjeg/chat.nvim/commit/c7eb66b1ec5931119dd2aad16f62ec188bef24a6))
* improve on_exit function ([6dcb5da](https://github.com/wsdjeg/chat.nvim/commit/6dcb5da1d528186b71ac160d53381677b896e489))
* make sure on_progress_exit is called later ([f6a7b0f](https://github.com/wsdjeg/chat.nvim/commit/f6a7b0fc9c375b9789eedb9a325b64fd598d347a))
* make sure tool_calls is not vim.NIL ([20a2406](https://github.com/wsdjeg/chat.nvim/commit/20a2406a7eb57fe54b86042dc2b6f805abd5b2e0))
* only log none empty line ([cd2acba](https://github.com/wsdjeg/chat.nvim/commit/cd2acba4ea1a52a9096a724ae3c4e9353b3f4917))
* remove usage debug line ([55a1cb0](https://github.com/wsdjeg/chat.nvim/commit/55a1cb043a1450d4b01b799b1bc65f37b4a59ae9))
* set current provider only when session exist ([c1c7df2](https://github.com/wsdjeg/chat.nvim/commit/c1c7df2360b7afc33e4a385b07f2365e36ed61af))
* tool_calls message ([2e2a31e](https://github.com/wsdjeg/chat.nvim/commit/2e2a31ea6c1c7e00538f79ca123349be0550148a))
* unique time key ([3f89995](https://github.com/wsdjeg/chat.nvim/commit/3f89995ae4280eda6ece00f3a4ea46c0ac5e7fc7))
* use stdout/stderr debug ([35902fd](https://github.com/wsdjeg/chat.nvim/commit/35902fdfd285d5c7e6991c0437973e4c89d5c414))
* **window:** disable result window linebreak ([8d601da](https://github.com/wsdjeg/chat.nvim/commit/8d601dafab41c336b62af4bcfe079670d1d312fe))

## [1.1.0](https://github.com/wsdjeg/chat.nvim/compare/v1.0.0...v1.1.0) (2026-02-09)


### Features

* add `:Chat new` to create new session ([f64eb16](https://github.com/wsdjeg/chat.nvim/commit/f64eb16cd4eaab6347ddc572e237a1b05cb3b53e))
* add `:Chat next/prev` commands ([e53604f](https://github.com/wsdjeg/chat.nvim/commit/e53604f85d123004e590ad7c1e6c49a6155dba0e))
* add `alt-h/l` key bindings to change session ([a91b037](https://github.com/wsdjeg/chat.nvim/commit/a91b0376e1d43e38ae6de893ebcf1808f5254e4b))
* add `github` provider for github.ai ([08da8b6](https://github.com/wsdjeg/chat.nvim/commit/08da8b6199a4c9b5c0a87eda5e31d55fc50d3cef))
* add chat windows ([6ee15f7](https://github.com/wsdjeg/chat.nvim/commit/6ee15f780ac388bddc87b0659262d43cc714be4b))
* add chat_model source ([b54c147](https://github.com/wsdjeg/chat.nvim/commit/b54c147089d83f9ff10aa8b5606bfaab8d34c99b))
* add chat.log module ([d10f75c](https://github.com/wsdjeg/chat.nvim/commit/d10f75cdfa3c07cf53d8e5384ca7fdc8bca23908))
* add moonshot provider ([fa126d5](https://github.com/wsdjeg/chat.nvim/commit/fa126d5ff94830a4128523c19b87c7b0b8de7381))
* add openrouter provider ([fa2b146](https://github.com/wsdjeg/chat.nvim/commit/fa2b146ac8c79bbeaa4d472213b00fc1556e8b92))
* add picker chat_provider source ([c657006](https://github.com/wsdjeg/chat.nvim/commit/c65700642317ab8c26937fa0f5438475d77356f2))
* add picker-chat source ([f363119](https://github.com/wsdjeg/chat.nvim/commit/f363119a31f8082e60e1c1abd32316d365b23b3a))
* add sessions support ([44ac3ae](https://github.com/wsdjeg/chat.nvim/commit/44ac3ae4e134d2e2a2c5b254aed111041e4f6028))
* add tools support ([72fb859](https://github.com/wsdjeg/chat.nvim/commit/72fb859a8f986e5a0e42ee79dc2427544f3bb132))
* add user command completion ([35b204b](https://github.com/wsdjeg/chat.nvim/commit/35b204b171013727f46acbe48af5659a8fb25b79))
* add windows title ([e2869bd](https://github.com/wsdjeg/chat.nvim/commit/e2869bdc196781a9e091d4d792d15daa79e884b3))
* AI help you to setup chat.nvim ([79265c3](https://github.com/wsdjeg/chat.nvim/commit/79265c3ff2828de5a2c8b9c68bd30b7547ce3591))
* handle api error chunk ([808f391](https://github.com/wsdjeg/chat.nvim/commit/808f39127b94224d816dda40afd9997353869bbd))
* make provider request function return jobid ([a6adbfd](https://github.com/wsdjeg/chat.nvim/commit/a6adbfd3d647472c4d86d4dea894f35ff79c0210))
* support config border ([99b905b](https://github.com/wsdjeg/chat.nvim/commit/99b905b7fc1cf6ebf42a4605a24b9c3ad302dfe9))
* support custom tools ([29dbe03](https://github.com/wsdjeg/chat.nvim/commit/29dbe03e338e3ec9a6b30ca7f3eacb9e498ab4e8))
* support displaying token usage ([35c5bfa](https://github.com/wsdjeg/chat.nvim/commit/35c5bfa194d30619eabd52888fcf8ec7f63a65fa))
* support retry after cancel requesting ([ea10753](https://github.com/wsdjeg/chat.nvim/commit/ea107530b969f87aff687cdd33bcdac74093670a))
* support stream handle ([7101d62](https://github.com/wsdjeg/chat.nvim/commit/7101d626b9ed28bbe8d0c13eaae6245db5d8876b))
* use setup to change api_key and provider ([d5e7be2](https://github.com/wsdjeg/chat.nvim/commit/d5e7be256df1e9e223b8560c4311e389344f6f59))


### Bug Fixes

* check moonshot and github api_key ([77474dc](https://github.com/wsdjeg/chat.nvim/commit/77474dccbf6db87a36bee88eefb2b35f0241b00e))
* clear previous content ([dedbe1a](https://github.com/wsdjeg/chat.nvim/commit/dedbe1a5742d06295e168125ef6ef9a72aaeacd2))
* enable wrap in result window ([ab1697d](https://github.com/wsdjeg/chat.nvim/commit/ab1697d39da3b48d5d8565afc82521320efad212))
* fix deepseek api_key ([27de798](https://github.com/wsdjeg/chat.nvim/commit/27de79828560d684ccac931371c4fa2a9fa62db7))
* fix setup function ([2001b6c](https://github.com/wsdjeg/chat.nvim/commit/2001b6cf5ee825776b90e755a84268fce057036d))
* fix user message ([a81fd32](https://github.com/wsdjeg/chat.nvim/commit/a81fd32cafc2e5f94418385db6b0c6862fdd6240))
* handle error response ([fddf4b0](https://github.com/wsdjeg/chat.nvim/commit/fddf4b0e9377a8a9cf5fc5bd0fe6c14907adfafe))
* handle http error ([aebc5dc](https://github.com/wsdjeg/chat.nvim/commit/aebc5dcf28ca64d1da10530e34acc41c7b884d60))
* handle json parse error ([6540cfb](https://github.com/wsdjeg/chat.nvim/commit/6540cfb8c1a7af804ef330cea131e6e988be35b1))
* improve message UI ([c80c6aa](https://github.com/wsdjeg/chat.nvim/commit/c80c6aae83bddcee683af4e62b95733b05cf2231))
* make sure the buf prompt_win is prompt_buf ([cf57ddb](https://github.com/wsdjeg/chat.nvim/commit/cf57ddbe84ed27c9c9047124e25246fbd09d15a7))
* remove extra space on result_buf ([46e704d](https://github.com/wsdjeg/chat.nvim/commit/46e704d6c5d1aa667229867275da0ee23691f64a))
* remove unsupported thinking ([4b34ef3](https://github.com/wsdjeg/chat.nvim/commit/4b34ef3932ae72b333c6123082de33a8ee8345d5))
* send tool_call error to AI ([a8ecb17](https://github.com/wsdjeg/chat.nvim/commit/a8ecb17816c0a06525c763e8d3cf86d65225c4c9))
* setup will clear api-key ([18b7106](https://github.com/wsdjeg/chat.nvim/commit/18b71061d57a63bd17cc46aa049d07dd1d48b073))
* use stdin to send body ([3f42776](https://github.com/wsdjeg/chat.nvim/commit/3f427762779ff9ffe645fd6683195da0b234731d))

## 1.0.0 (2026-02-02)


### Features

* init version ([2f9c580](https://github.com/wsdjeg/chat.nvim/commit/2f9c580ed161ccca6ffdbb61a6a6be08aa5d9b16))
