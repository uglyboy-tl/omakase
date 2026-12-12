# 待办

- [ ] 弹窗宽度有两处来源：插件传给 `omakase ui-popup --width` 的值，和 rasi 模板里的 `window { width }`。改一处忘另一处，正常路径和 fallback 的宽度就会不一致。倾向删掉模板里的 `width`。
- [ ] `bin/omakase` 里判断「第一个参数是不是插件 alias」的条件（`[[ ${1-} && ${1-} != -* && ! -v ... ]]`）还想再简化，以后一起改。
- [ ] 入口启动剩余的加载期 `$()` 还没清：模块顶层 `$(path.*)` 共 9 处（config 2、scan 3、render 1、ui-theme 1、toggle 1、log 1），每处约 0.4ms。其中 scan 的 3 处、config 的 2 处是同一个量，合并成一次可省约 1.7ms。（`${SCRIPT_NAME,,}` 内联、`_config_load` 惰性、`$UID`、`bin/` 的 readlink 已做）
- [ ] 插件 alias 覆盖内置子命令的能力没了（旧版可覆盖，现在内置优先），但 `bin/omakase` 的 NOTICE 和 `plugins/DESIGN.md` 仍写着「可覆盖同名子命令」，`PLUGIN_ALIAS_RESERVED` 也不再参与 NOTICE 渲染。要么恢复覆盖，要么把文档改成「不能覆盖内置子命令」。
