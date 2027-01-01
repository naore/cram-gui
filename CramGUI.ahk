#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent

; Cram 桌面控制台
; A native AutoHotkey v2 front-end for cram 2.0.2.
; Arguments are passed directly to cram.exe as an argv array (never through cmd.exe).

global APP_NAME := "Cram 桌面控制台"
global APP_VERSION := "1.2"
global TARGET_CRAM_VERSION := "2.0.2"

if (A_Args.Length >= 1 && A_Args[1] = "--self-test")
    CramGuiApp.RunSelfTest(A_Args.Length >= 2 ? A_Args[2] : "")
else
    app := CramGuiApp(true)

class CramGuiApp {
    static W := 1260
    static H := 680
    static SIDEBAR_W := 194
    static MAIN_X := 212
    static FORM_W := 558
    static LOG_X := 786
    static LOG_W := 462
    static CY := 94
    static FONT := "Microsoft YaHei UI"
    static MONO := "Consolas"

    __New(showWindow := true, testMode := false) {
        this.gui := ""
        this.pages := Map()
        this.pageIds := []
        this.navLists := []
        this.navMap := Map()
        this.currentPage := ""
        this.switching := false
        this.logText := ""
        this.detectedVersion := TARGET_CRAM_VERSION
        this.job := {running: false}
        this.settingsPath := CramGuiApp.DefaultSettingsPath()
        this.legacySettingsPath := EnvGet("APPDATA") "\CramGUI\settings.ini"
        if testMode {
            ; Self-tests must never read or overwrite the user's real configuration.
            this.settingsPath := A_Temp "\CramGUI-selftest-" A_TickCount ".ini"
            this.legacySettingsPath := A_Temp "\CramGUI-selftest-legacy-" A_TickCount ".ini"
        }

        this.meta := this.BuildMetadata()
        this.cramExe := this.ResolveCram()
        if !this.cramExe {
            if testMode {
                this.cramExe := "C:\Cram\cram.exe"
            } else {
                this.cramExe := this.PromptForCram()
                if !this.cramExe
                    ExitApp
            }
        }

        this.BuildGui()
        this.SelectPage("create")
        this.UpdateBackendUi()
        this.RefreshPreview()
        this.AppendLog("就绪。请选择左侧操作，填写参数后点击“执行当前操作”。`n")
        this.AppendLog("提示：命令会直接传给 cram.exe，不经过命令提示符；密码只用于本次执行，不会写入日志或设置。`n")

        if showWindow {
            this.gui.Show("w" CramGuiApp.W " h" CramGuiApp.H " Center")
            SetTimer(() => this.PollJob(), 60)
        }
    }

    BuildMetadata() {
        return Map(
            "create", {nav: "创建归档", title: "创建归档", desc: "把文件与文件夹打包为 cram、ZIP、7z 或 tar 系归档，可按需压缩、加密和无损重组 JPEG。"},
            "extract", {nav: "解压归档", title: "解压归档", desc: "将归档内容解压到指定文件夹；可选 --skip 保留已存在且内容一致的文件。"},
            "list", {nav: "查看内容", title: "查看内容", desc: "列出归档条目、原始大小与加密标记，不解压也不修改文件。"},
            "test", {nav: "完整性校验", title: "完整性校验", desc: "完整解码并核对校验和，不写入任何文件；发现损坏时 cram 会返回失败退出码。"},
            "convert", {nav: "格式转换", title: "格式转换", desc: "把已有归档转换为目标扩展名对应的格式，可重新设置压缩、加密与 JPEG 重组。"},
            "download", {nav: "分段下载", title: "分段下载", desc: "用多个连接或多个镜像下载文件，支持 Metalink、SHA-256 校验，以及下载后自动解压。"},
            "mount", {nav: "挂载归档", title: "挂载归档", desc: "通过 Windows ProjFS 将归档挂载为虚拟文件夹，也可管理可恢复挂载记录。"},
            "dedup", {nav: "查找重复", title: "查找重复", desc: "跨文件夹查找字节完全相同的文件与视觉相似图片；默认只报告，回收操作需显式确认。"},
            "recovery", {nav: "冗余恢复", title: "冗余恢复", desc: "生成 Reed-Solomon 冗余旁路文件，校验数据完整性，并在损坏时重建文件。"},
            "sign", {nav: "生成签名", title: "生成签名", desc: "使用 Ed25519 私钥为文件创建独立的 .cramsig 签名旁路文件。"},
            "verify", {nav: "验证签名", title: "验证签名", desc: "验证文件签名与 BLAKE3 哈希；可选固定签名者公钥，避免只验证完整性。"},
            "keygen", {nav: "签名密钥", title: "签名密钥", desc: "生成新的 Ed25519 签名密钥。私钥文件请妥善保管，cram 不会覆盖已有密钥。"},
            "sfx", {nav: "自解压程序", title: "自解压程序", desc: "把 .cram 归档与解压存根组合成一个自解压可执行文件。"},
            "shell", {nav: "资源管理器菜单", title: "资源管理器菜单", desc: "在当前用户的范围安装、移除或查看 Cram 的资源管理器右键菜单集成。"},
            "update", {nav: "更新程序", title: "更新程序", desc: "检查并安装官方最新版本；更新会下载、校验 SHA-256，然后替换当前 cram.exe。"},
            "diag", {nav: "诊断报告", title: "诊断报告", desc: "切换详细诊断记录，或生成可附在问题报告中的本地诊断文本；不会上传任何内容。"},
            "about", {nav: "关于与版本", title: "关于与版本", desc: "查看版本信息、选择 cram 程序目录、保存本地配置并检查随包组件是否齐全。"}
        )
    }

    ; ---------------------------------------------------------------- settings / backend

    ResolveCram() {
        savedDir := this.ReadBackendDirFromConfig()
        if (savedDir != "") {
            exe := this.FindCramInDir(savedDir)
            if (exe != "")
                return exe
        }
        legacyDir := this.ReadLegacyBackendDir()
        if (legacyDir != "") {
            exe := this.FindCramInDir(legacyDir)
            if (exe != "") {
                ; Migrate the old %APPDATA% setting to the local INI when possible.
                try this.SaveBackendDir(this.AbsolutePath(this.CleanPath(legacyDir)), false)
                return exe
            }
        }
        candidates := [
            A_ScriptDir "\cram.exe",
            A_ScriptDir "\bin\cram.exe",
            A_ScriptDir "\..\cram.exe",
            A_ScriptDir "\..\bin\cram.exe",
            A_ScriptDir "\..\cram-v2.0.2-x86_64-pc-windows-gnu\cram.exe",
            A_ScriptDir "\cram-v2.0.2-x86_64-pc-windows-gnu\cram.exe"
        ]
        for p in candidates {
            if FileExist(p)
                return this.AbsolutePath(p)
        }
        return ""
    }

    JoinPath(dir, leaf) {
        return RTrim(dir, "\/") "\" leaf
    }

    static DefaultSettingsPath() {
        return A_ScriptDir "\CramGUI.ini"
    }

    BackendDir() {
        SplitPath(this.cramExe, , &dir)
        return dir
    }

    FindCramInDir(dir) {
        dir := this.CleanPath(dir)
        if (dir = "" || !FileExist(dir) || !InStr(FileExist(dir), "D"))
            return ""
        dir := this.AbsolutePath(dir)
        exe := this.JoinPath(dir, "cram.exe")
        if (FileExist(exe) && !InStr(FileExist(exe), "D"))
            return this.AbsolutePath(exe)
        return ""
    }

    AbsolutePath(p) {
        try
            return ComObject("Scripting.FileSystemObject").GetAbsolutePathName(p)
        catch
            return p
    }

    ReadBackendDirFromConfig() {
        if !FileExist(this.settingsPath)
            return ""
        text := ""
        try {
            f := FileOpen(this.settingsPath, "r", "UTF-8")
            text := f.Read()
            f.Close()
        } catch {
            return ""
        }
        inBackend := false
        for rawLine in StrSplit(StrReplace(text, "`r`n", "`n"), "`n") {
            line := Trim(rawLine, " `t")
            if (line = "" || SubStr(line, 1, 1) = ";" || SubStr(line, 1, 1) = "#")
                continue
            if (SubStr(line, 1, 1) = "[" && SubStr(line, -1, 1) = "]") {
                section := Trim(SubStr(line, 2, StrLen(line) - 2))
                inBackend := (StrLower(section) = "backend")
                continue
            }
            if (inBackend && SubStr(line, 1, 4) = "dir=")
                return this.CleanPath(SubStr(line, 5))
        }
        return ""
    }

    ReadLegacyBackendDir() {
        if !FileExist(this.legacySettingsPath)
            return ""
        try {
            savedDir := Trim(IniRead(this.legacySettingsPath, "general", "dir", ""), " `t`r`n")
            if (savedDir != "")
                return savedDir
            savedExe := Trim(IniRead(this.legacySettingsPath, "general", "cram", ""), " `t`r`n")
            if (savedExe = "")
                return ""
            SplitPath(this.CleanPath(savedExe), , &dir)
            return dir
        } catch {
            return ""
        }
    }

    SaveBackendDir(dir, showErrors := true) {
        tmp := this.settingsPath ".tmp"
        try {
            SplitPath(this.settingsPath, , &cfgDir)
            if (cfgDir != "")
                DirCreate(cfgDir)
            content := "; Cram 桌面控制台本地配置（UTF-8）`r`n"
                . "; 可在“关于与版本”页面修改，也可编辑后重新启动程序。`r`n"
                . "[backend]`r`n"
                . "dir=" dir "`r`n"
            f := FileOpen(tmp, "w", "UTF-8")
            f.Write(content)
            f.Close()
            FileMove(tmp, this.settingsPath, 1)
            return true
        } catch as e {
            try FileDelete(tmp)
            if showErrors
                MsgBox("无法保存本地配置文件：`n" this.settingsPath "`n`n" e.Message, APP_NAME, "Icon!")
            return false
        }
    }

    PromptForCram() {
        Loop {
            dir := FileSelect("D", A_ScriptDir, "请选择 cram 程序目录（其中包含 cram.exe）")
            if !dir
                return ""
            exe := this.FindCramInDir(dir)
            if (exe != "") {
                this.cramExe := exe
                this.SaveBackendDir(this.BackendDir())
                return exe
            }
            MsgBox("所选目录中没有 cram.exe：`n" dir "`n`n请选择实际包含 cram.exe 的程序目录；路径可以包含中文和空格。", APP_NAME, "Icon!")
        }
    }

    ChooseBackendDirectory() {
        if this.job.running {
            this.Notify("当前有任务正在运行，请先停止或等待完成。", "运行中")
            return
        }
        dir := FileSelect("D", this.BackendDir(), "选择 cram 程序目录（其中包含 cram.exe）")
        if !dir
            return
        this.pages["about"].ctl["cramDir"].Value := this.AbsolutePath(dir)
        this.ApplyBackendDirectory()
    }

    ChooseBackendExe() {
        if this.job.running {
            this.Notify("当前有任务正在运行，请先停止或等待完成。", "运行中")
            return
        }
        exe := FileSelect(3, this.BackendDir(), "选择 cram.exe", "cram 程序 (cram.exe)")
        if !exe
            return
        this.AdoptBackend(exe)
    }

    ApplyBackendDirectory(showErrors := true) {
        if this.job.running {
            if showErrors
                this.Notify("当前有任务正在运行，请先停止或等待完成。", "运行中")
            return false
        }
        raw := this.pages["about"].ctl["cramDir"].Value
        exe := this.FindCramInDir(raw)
        if (exe = "") {
            if showErrors {
                dirText := this.CleanPath(raw)
                if (dirText = "")
                    dirText := "（空路径）"
                MsgBox("该目录中没有找到 cram.exe：`n`n" dirText "`n`n请选择或粘贴包含 cram.exe 的程序目录。`n路径可以包含中文、空格，也可以带引号。", APP_NAME, "Icon!")
            }
            return false
        }
        return this.AdoptBackend(exe, showErrors)
    }

    AdoptBackend(exe, showErrors := true) {
        exe := this.CleanPath(exe)
        if (exe = "" || !FileExist(exe) || InStr(FileExist(exe), "D")) {
            if showErrors
                MsgBox("找不到可执行的 cram.exe：`n`n" exe, APP_NAME, "Icon!")
            return false
        }
        exe := this.AbsolutePath(exe)
        SplitPath(exe, , &dir)
        this.cramExe := exe
        saved := this.SaveBackendDir(dir, showErrors)
        this.detectedVersion := "待验证"
        if this.HasProp("aboutVersionLabel")
            this.aboutVersionLabel.Text := "版本：等待“运行 --version”验证新后端"
        this.UpdateBackendUi()
        this.AppendLog("`n后端已切换为：`n" exe "`n")
        if saved {
            this.AppendLog("已保存到本地配置：" this.settingsPath "`n")
            this.SetStatus("idle", "已切换后端 · 已保存到 CramGUI.ini · 点击“运行 --version”验证版本")
        } else {
            this.SetStatus("warn", "已切换后端，但本地配置保存失败")
        }
        this.RefreshPreview()
        return true
    }

    UpdateBackendUi() {
        if this.pages.Has("about") {
            SplitPath(this.cramExe, , &dir)
            this.pages["about"].ctl["cramDir"].Value := dir
            extractExists := FileExist(dir "\cram-extract.exe") != ""
            shellExists := FileExist(dir "\cram_shell.dll") != ""
            this.aboutComponentsLabel.Text :=
                (extractExists ? "cram-extract.exe：已找到（自解压需要）" : "cram-extract.exe：缺失（make-sfx 不可用）") "`n"
                . (shellExists ? "cram_shell.dll：已找到（资源管理器菜单需要）" : "cram_shell.dll：缺失（shell install 不可用）")
            this.aboutComponentsLabel.SetFont("s9 " (extractExists && shellExists ? "c0F766E" : "cB45309"), CramGuiApp.FONT)
        }
        if this.HasProp("backendLabel")
            this.backendLabel.Text := "● 后端已定位`ncram " this.detectedVersion
        if this.HasProp("versionBadge")
            this.versionBadge.Text := "cram " this.detectedVersion " · Windows x64"
    }

    ; ---------------------------------------------------------------- GUI shell

    BuildGui() {
        this.gui := Gui("+OwnDialogs -Resize -MaximizeBox", APP_NAME " " APP_VERSION)
        this.gui.BackColor := "F4F6FA"
        this.gui.SetFont("s10 c111827", CramGuiApp.FONT)
        this.gui.OnEvent("Close", (*) => this.OnGuiClose())
        this.gui.OnEvent("Escape", (*) => this.OnEscape())

        ; Sidebar background and divider.
        this.gui.AddText("x0 y0 w" CramGuiApp.SIDEBAR_W " h" CramGuiApp.H " BackgroundWhite", "")
        this.gui.AddText("x" (CramGuiApp.SIDEBAR_W - 1) " y0 w1 h" CramGuiApp.H " BackgroundDDE3EC", "")

        brand := this.gui.AddText("x20 y13 w154 h38", "CRAM")
        brand.SetFont("s24 c2457D6 Bold", "Segoe UI")
        sub := this.gui.AddText("x21 y49 w150 h20", "桌面控制台  ·  v" APP_VERSION)
        sub.SetFont("s9 c6B7280", CramGuiApp.FONT)

        this.BuildNavigation()

        this.backendLabel := this.gui.AddText("x20 y638 w160 h38", "● 后端已定位`ncram " this.detectedVersion)
        this.backendLabel.SetFont("s9 c0F766E", CramGuiApp.FONT)

        ; Main header.
        this.titleLabel := this.gui.AddText("x" CramGuiApp.MAIN_X " y14 w760 h32", "")
        this.titleLabel.SetFont("s18 c111827 Bold", CramGuiApp.FONT)
        this.descLabel := this.gui.AddText("x" CramGuiApp.MAIN_X " y48 w850 h27", "")
        this.descLabel.SetFont("s10 c6B7280", CramGuiApp.FONT)
        this.versionBadge := this.gui.AddText("x1000 y27 w248 h22 Right", "cram " this.detectedVersion " · Windows x64")
        this.versionBadge.SetFont("s9 c6B7280", CramGuiApp.FONT)

        ; Log header.
        logTitle := this.gui.AddText("x" CramGuiApp.LOG_X " y89 w140 h23", "运行输出")
        logTitle.SetFont("s11 c111827 Bold", CramGuiApp.FONT)
        this.statusLabel := this.gui.AddText("x880 y92 w368 h22 Right", "就绪")
        this.statusLabel.SetFont("s9 c6B7280", CramGuiApp.FONT)

        this.logEdit := this.gui.AddEdit("x" CramGuiApp.LOG_X " y112 w" CramGuiApp.LOG_W " h" (CramGuiApp.H - 188) " ReadOnly +Multi +VScroll Background111827 cE5E7EB")
        this.logEdit.SetFont("s9 cE5E7EB", CramGuiApp.MONO)

        ; Page forms.
        this.BuildPages()

        ; Footer: preview, global options and actions.
        previewLabel := this.gui.AddText("x" CramGuiApp.MAIN_X " y" (CramGuiApp.H - 73) " w430 h20", "命令预览（密码显示为 •••）")
        previewLabel.SetFont("s9 c6B7280", CramGuiApp.FONT)

        this.diagChk := this.gui.AddCheckBox("x842 y" (CramGuiApp.H - 76) " w180 h23", "本次运行生成诊断报告")
        this.diagChk.SetFont("s9 c374151", CramGuiApp.FONT)
        this.diagChk.OnEvent("Click", (*) => this.OnDiagCheckChanged())

        this.fullChk := this.gui.AddCheckBox("x1026 y" (CramGuiApp.H - 76) " w210 h23", "报告中包含真实路径")
        this.fullChk.SetFont("s9 c374151", CramGuiApp.FONT)
        this.fullChk.OnEvent("Click", (*) => this.RefreshPreview())

        this.previewEdit := this.gui.AddEdit("x" CramGuiApp.MAIN_X " y" (CramGuiApp.H - 51) " w506 h28 ReadOnly -Wrap BackgroundWhite c374151")
        this.previewEdit.SetFont("s9 c374151", CramGuiApp.MONO)

        this.runBtn := this.gui.AddButton("x726 y" (CramGuiApp.H - 51) " w165 h28 Default", "执行当前操作")
        this.runBtn.SetFont("s10 c111827 Bold", CramGuiApp.FONT)
        this.runBtn.OnEvent("Click", (*) => this.RunCurrent())

        this.stopBtn := this.gui.AddButton("x899 y" (CramGuiApp.H - 51) " w82 h28 Disabled", "停止")
        this.stopBtn.OnEvent("Click", (*) => this.StopCurrent())

        this.copyBtn := this.gui.AddButton("x989 y" (CramGuiApp.H - 51) " w90 h28", "复制命令")
        this.copyBtn.OnEvent("Click", (*) => this.CopyCommand())

        this.saveBtn := this.gui.AddButton("x1087 y" (CramGuiApp.H - 51) " w90 h28", "保存输出")
        this.saveBtn.OnEvent("Click", (*) => this.SaveOutput())

        this.clearBtn := this.gui.AddButton("x1185 y" (CramGuiApp.H - 51) " w63 h28", "清空")
        this.clearBtn.OnEvent("Click", (*) => this.ClearLog())
    }

    BuildNavigation() {
        sections := [
            {title: "归档与转换", ids: ["create", "extract", "list", "test", "convert"]},
            {title: "传输与浏览", ids: ["download", "mount"]},
            {title: "清理与保护", ids: ["dedup", "recovery", "sign", "verify", "keygen"]},
            {title: "系统与维护", ids: ["sfx", "shell", "update", "diag", "about"]}
        ]
        y := 82
        for sec in sections {
            lbl := this.gui.AddText("x20 y" y " w154 h18", sec.title)
            lbl.SetFont("s9 c6B7280 Bold", CramGuiApp.FONT)
            y += 19
            h := sec.ids.Length * 25 + 6
            lv := this.gui.AddListView("x11 y" y " w174 h" h " -Hdr -Multi -Grid -E0x200 BackgroundWhite c172033", [""])
            lv.SetFont("s10 c172033", CramGuiApp.FONT)
            lv.ModifyCol(1, 164)
            for id in sec.ids {
                row := lv.Add("", this.meta[id].nav)
                this.navMap[id] := {lv: lv, row: row}
            }
            this.BindNavList(lv)
            this.navLists.Push(lv)
            y += h + 9
        }
    }

    BindNavList(lv) {
        lv.OnEvent("ItemSelect", (ctrl, row, selected) => this.OnNavSelect(lv, row, selected))
    }

    OnNavSelect(lv, row, selected) {
        if (this.switching || !selected || row < 1 || this.currentPage = "")
            return
        for id, info in this.navMap {
            if (info.lv.Hwnd = lv.Hwnd && info.row = row) {
                if (id != this.currentPage)
                    this.SelectPage(id)
                return
            }
        }
    }

    SelectPage(id) {
        if !this.pages.Has(id)
            return
        this.currentPage := id
        for pid, pageObj in this.pages {
            for ctl in pageObj.controls
                ctl.Visible := (pid = id)
        }
        pg := this.pages[id]
        this.titleLabel.Text := pg.title
        this.descLabel.Text := pg.desc
        this.switching := true
        for lv in this.navLists
            lv.Modify(0, "-Select -Focus")
        sel := this.navMap[id]
        sel.lv.Modify(sel.row, "Select Focus Vis")
        this.switching := false
        this.UpdateDefaultButton(id)
        this.UpdateGlobalOptionUi()
        this.RefreshPreview()
    }

    UpdateDefaultButton(id) {
        if (!this.HasProp("runBtn") || !this.pages.Has("about") || !this.pages["about"].ctl.Has("applyDirBtn"))
            return
        if (id = "about") {
            try this.runBtn.Opt("-Default")
            try this.pages["about"].ctl["applyDirBtn"].Opt("+Default")
        } else {
            try this.pages["about"].ctl["applyDirBtn"].Opt("-Default")
            try this.runBtn.Opt("+Default")
        }
    }

    UpdateGlobalOptionUi() {
        allow := this.SupportsGlobalDiag(this.currentPage)
        this.diagChk.Enabled := allow
        this.fullChk.Enabled := allow && this.diagChk.Value
        if !allow {
            this.diagChk.Value := 0
            this.fullChk.Value := 0
        } else if !this.diagChk.Value {
            this.fullChk.Value := 0
        }
    }

    SupportsGlobalDiag(pageId) {
        switch pageId {
            case "create", "extract", "list", "test", "convert", "download", "dedup", "shell", "update", "diag":
                return true
        }
        return false
    }

    OnDiagCheckChanged() {
        this.UpdateGlobalOptionUi()
        this.RefreshPreview()
    }

    ; ---------------------------------------------------------------- control helpers

    NewPage(id) {
        info := this.meta[id]
        pg := {id: id, title: info.title, desc: info.desc, controls: [], ctl: Map()}
        this.pages[id] := pg
        this.pageIds.Push(id)
        return pg
    }

    Reg(pg, key, ctl) {
        if (key != "")
            pg.ctl[key] := ctl
        pg.controls.Push(ctl)
        return ctl
    }

    AddText(pg, text, x, y, w := 0, h := 0, fontOpt := "") {
        opts := "x" (CramGuiApp.MAIN_X + x) " y" (CramGuiApp.CY + y)
        if (w > 0)
            opts .= " w" w " +Wrap"
        if (h > 0)
            opts .= " h" h
        ctl := this.gui.AddText(opts, text)
        if (fontOpt != "")
            ctl.SetFont(fontOpt, CramGuiApp.FONT)
        return this.Reg(pg, "", ctl)
    }

    AddSection(pg, text, y) {
        return this.AddText(pg, text, 0, y, 558, 22, "s10 c2457D6 Bold")
    }

    AddLabel(pg, text, x, y, w := 0) {
        return this.AddText(pg, text, x, y, w, 20)
    }

    AddHint(pg, text, x, y, w := 558, h := 0, fontOpt := "s9 c6B7280") {
        return this.AddText(pg, text, x, y, w, h, fontOpt)
    }

    AddEdit(pg, key, x, y, w, h := 0, value := "", extra := "") {
        opts := "x" (CramGuiApp.MAIN_X + x) " y" (CramGuiApp.CY + y) " w" w
        if (h > 0)
            opts .= " h" h
        if (extra != "")
            opts .= " " extra
        ctl := this.gui.AddEdit(opts)
        ctl.Value := value
        this.BindChange(ctl)
        return this.Reg(pg, key, ctl)
    }

    AddCombo(pg, key, x, y, w, items, defaultIndex := 1, callback := "") {
        ctl := this.gui.AddDropDownList("x" (CramGuiApp.MAIN_X + x) " y" (CramGuiApp.CY + y) " w" w " Choose" defaultIndex, items)
        this.BindChange(ctl, callback)
        return this.Reg(pg, key, ctl)
    }

    AddCheck(pg, key, text, x, y, w, checked := false, callback := "") {
        ctl := this.gui.AddCheckBox("x" (CramGuiApp.MAIN_X + x) " y" (CramGuiApp.CY + y) " w" w " h23", text)
        ctl.Value := checked ? 1 : 0
        this.BindChange(ctl, callback)
        return this.Reg(pg, key, ctl)
    }

    AddButton(pg, text, x, y, w, h, handler) {
        ctl := this.gui.AddButton("x" (CramGuiApp.MAIN_X + x) " y" (CramGuiApp.CY + y) " w" w " h" h, text)
        ctl.SetFont("s9 c1F2937", CramGuiApp.FONT)
        ctl.OnEvent("Click", handler)
        return this.Reg(pg, "", ctl)
    }

    AddFileField(pg, key, label, x, y, editW := 474, mode := "open", buttonText := "浏览…") {
        this.AddLabel(pg, label, x, y)
        edit := this.AddEdit(pg, key, x, y + 21, editW)
        btn := this.AddButton(pg, buttonText, x + editW + 6, y + 21, 78, 23, this.CreateBrowseHandler(edit, mode))
        pg.ctl[key "_browse"] := btn
        return edit
    }

    BindChange(ctrl, callback := "") {
        eventName := (ctrl.Type = "CheckBox") ? "Click" : "Change"
        ctrl.OnEvent(eventName, ObjBindMethod(this, "HandleControlChange", callback))
    }

    HandleControlChange(callback, ctrl, info := "") {
        if (callback != "")
            callback.Call()
        this.RefreshPreview()
    }

    CreateBrowseHandler(editCtrl, mode, picker := "") {
        ; The native Click event passes its own arguments after the bound ones.
        ; This variadic wrapper keeps the handler valid for both Button events and direct tests.
        return ((*) => this.BrowseAndSet(editCtrl, mode, picker))
    }

    BrowseAndSet(editCtrl, mode, picker := "") {
        p := IsObject(picker) ? picker.Call() : this.PickPathForMode(mode)
        if p {
            editCtrl.Value := p
            this.RefreshPreview()
        }
    }

    PickPathForMode(mode) {
        p := ""
        if (mode = "folder") {
            p := FileSelect("D", , "选择文件夹")
        } else if (mode = "save") {
            p := FileSelect("S", , "选择输出文件", "所有文件 (*.*)")
        } else if (mode = "cram") {
            p := FileSelect(3, , "选择 cram 归档", "归档与可执行文件 (*.cram; *.zip; *.7z; *.tar; *.iso; *.rar; *.exe)")
        } else if (mode = "exe") {
            p := FileSelect(3, , "选择程序", "程序 (*.exe)")
        } else if (mode = "key") {
            p := FileSelect(3, , "选择签名密钥", "所有文件 (*.*)")
        } else {
            p := FileSelect(3, , "选择文件", "所有文件 (*.*)")
        }
        return p
    }

    AppendPaths(editCtrl, paths) {
        if !IsObject(paths) {
            if (paths = "")
                return
            paths := [paths]
        }
        cur := RTrim(editCtrl.Value, "`r`n")
        for p in paths {
            if (p = "")
                continue
            if (cur != "")
                cur .= "`n"
            cur .= p
        }
        editCtrl.Value := cur
        this.RefreshPreview()
    }

    AddPathsDialog(editCtrl, folderMode) {
        if folderMode {
            p := FileSelect("D", , "选择要追加的文件夹")
            this.AppendPaths(editCtrl, p)
        } else {
            files := FileSelect("M3", , "选择要追加的文件", "所有文件 (*.*)")
            this.AppendPaths(editCtrl, files)
        }
    }

    ; ---------------------------------------------------------------- page builders

    BuildPages() {
        this.BuildCreatePage()
        this.BuildExtractPage()
        this.BuildListPage()
        this.BuildTestPage()
        this.BuildConvertPage()
        this.BuildDownloadPage()
        this.BuildMountPage()
        this.BuildDedupPage()
        this.BuildRecoveryPage()
        this.BuildSignPage()
        this.BuildVerifyPage()
        this.BuildKeygenPage()
        this.BuildSfxPage()
        this.BuildShellPage()
        this.BuildUpdatePage()
        this.BuildDiagPage()
        this.BuildAboutPage()
        this.UpdateDedupUi()
        this.UpdateMountUi()
        this.UpdateRecoveryUi()
        this.UpdateDiagUi()
    }

    BuildCreatePage() {
        pg := this.NewPage("create")
        this.AddSection(pg, "归档与内容", 0)
        this.AddFileField(pg, "archive", "目标归档（扩展名决定格式：.cram / .zip / .7z / .tar…）", 0, 26, 474, "save")

        this.AddLabel(pg, "输入文件或文件夹（每行一个）", 0, 78)
        this.AddButton(pg, "添加文件…", 322, 76, 108, 23, (*) => this.AddPathsDialog(pg.ctl["inputs"], false))
        this.AddButton(pg, "添加文件夹…", 436, 76, 122, 23, (*) => this.AddPathsDialog(pg.ctl["inputs"], true))
        this.AddEdit(pg, "inputs", 0, 99, 558, 102, "", "+Multi +WantReturn +VScroll")
        this.AddHint(pg, "可直接粘贴路径；支持资源管理器“复制文件地址”带引号的路径。每行一个条目。", 0, 205, 558, 17)

        this.AddSection(pg, "压缩与兼容性", 232)
        this.AddLabel(pg, "压缩级别", 0, 258)
        this.AddCombo(pg, "level", 0, 280, 180, [
            "自动平衡（--auto，默认）",
            "快速（--fast）",
            "更小体积（--small）",
            "极限压缩（--tiny）",
            "仅存储（--store）"
        ])
        this.AddLabel(pg, "JPEG 无损重组", 192, 258)
        this.AddCombo(pg, "jpeg", 192, 280, 170, [
            "默认（随压缩级别）",
            "启用（--recompress）",
            "禁用（--no-recompress）"
        ])
        this.AddLabel(pg, "Solid 数据块", 374, 258)
        this.AddCombo(pg, "solid", 374, 280, 184, [
            "默认（Solid）",
            "显式启用（--solid）",
            "每项独立（--no-solid）"
        ])

        this.AddSection(pg, "密码与安全", 316)
        this.AddLabel(pg, "加密密码（-p，可选）", 0, 342)
        this.AddEdit(pg, "password", 0, 364, 266, 0, "", "Password")
        this.AddLabel(pg, "隐藏归档内的文件名", 286, 342)
        this.AddCheck(pg, "encryptNames", "启用（--encrypt-names，仅 7z / cram）", 286, 366, 272)
        this.AddCheck(pg, "overwrite", "覆写已存在的目标归档（--overwrite）", 0, 402, 350)

        this.AddHint(pg, "支持创建 .cram、.zip、.7z、.tar、.tar.gz/.xz/.bz2/.lz4/.br/.zst。`n"
            . "隐藏文件名与 --no-solid 仅对相应格式生效；--tiny 会在 ZIP 上使用 zopfli。`n"
            . "cram 创建的是新归档；目标已存在时必须在界面中明确勾选覆写。", 0, 438, 558, 58)
    }

    BuildExtractPage() {
        pg := this.NewPage("extract")
        this.AddSection(pg, "归档与目标", 0)
        this.AddFileField(pg, "archive", "归档文件", 0, 26, 474, "cram")
        this.AddFileField(pg, "dest", "解压到（留空则使用归档旁的同名文件夹）", 0, 80, 474, "folder")
        this.AddHint(pg, "不填写目标时，foo.zip 会解压到 foo/，foo.tar.gz 会解压到 foo/。`n"
            . "默认会覆盖目标中的同名文件；需要保留已有文件时请使用 --skip。", 0, 135, 558, 36)

        this.AddSection(pg, "解密与写入", 178)
        this.AddLabel(pg, "归档密码（-p，可选）", 0, 204)
        this.AddEdit(pg, "password", 0, 226, 266, 0, "", "Password")
        this.AddCheck(pg, "skip", "跳过已存在且内容一致的文件（--skip）", 286, 228, 272)
        this.AddHint(pg, "若归档使用 --encrypt-names 隐藏文件名，也必须在此填写密码才能列出并解压。", 0, 268, 558, 34)
    }

    BuildListPage() {
        pg := this.NewPage("list")
        this.AddSection(pg, "归档", 0)
        this.AddFileField(pg, "archive", "要查看的归档文件", 0, 26, 474, "cram")
        this.AddLabel(pg, "归档密码（-p，可选）", 0, 80)
        this.AddEdit(pg, "password", 0, 102, 300, 0, "", "Password")
        this.AddHint(pg, "右侧会列出格式、条目数、每个条目的类型与原始大小、加密标记，以及未压缩总大小。", 0, 142, 558, 35)
    }

    BuildTestPage() {
        pg := this.NewPage("test")
        this.AddSection(pg, "归档", 0)
        this.AddFileField(pg, "archive", "要校验的归档文件", 0, 26, 474, "cram")
        this.AddLabel(pg, "归档密码（-p，可选）", 0, 80)
        this.AddEdit(pg, "password", 0, 102, 300, 0, "", "Password")
        this.AddHint(pg, "完整性校验会完整解码每一个条目并核对校验和，但不会把任何内容写入磁盘。`n"
            . "成功时输出 OK；发现损坏或解码失败时退出码非零。", 0, 142, 558, 38)
    }

    BuildConvertPage() {
        pg := this.NewPage("convert")
        this.AddSection(pg, "来源与目标", 0)
        this.AddFileField(pg, "source", "源归档（读取）", 0, 26, 474, "cram")
        this.AddFileField(pg, "dest", "目标归档（写入；扩展名决定目标格式）", 0, 80, 474, "save")

        this.AddSection(pg, "读取与写入密码", 136)
        this.AddLabel(pg, "源归档密码（-p，可选）", 0, 162)
        this.AddEdit(pg, "sourcePassword", 0, 184, 266, 0, "", "Password")
        this.AddLabel(pg, "目标加密密码（--encrypt，可选）", 286, 162)
        this.AddEdit(pg, "destPassword", 286, 184, 272, 0, "", "Password")

        this.AddSection(pg, "转换参数", 224)
        this.AddLabel(pg, "压缩级别", 0, 250)
        this.AddCombo(pg, "level", 0, 272, 178, [
            "自动平衡（--auto，默认）",
            "快速（--fast）",
            "更小体积（--small）",
            "极限压缩（--tiny）",
            "仅存储（--store）"
        ])
        this.AddLabel(pg, "JPEG 无损重组", 188, 250)
        this.AddCombo(pg, "jpeg", 188, 272, 172, [
            "默认（随压缩级别）",
            "启用（--recompress）",
            "禁用（--no-recompress）"
        ])
        this.AddLabel(pg, "Solid 数据块", 370, 250)
        this.AddCombo(pg, "solid", 370, 272, 188, [
            "默认（Solid）",
            "显式启用（--solid）",
            "每项独立（--no-solid）"
        ])
        this.AddCheck(pg, "encryptNames", "隐藏目标文件名（--encrypt-names，仅 7z / cram）", 0, 310, 375)
        this.AddCheck(pg, "overwrite", "覆写目标（--overwrite）", 386, 310, 172)
        this.AddHint(pg, "源密码只用于读取源归档，目标密码只用于加密输出，两者可以不同。`n"
            . "目标格式由输出扩展名决定；目标已存在时必须在界面中明确勾选覆写。", 0, 346, 558, 38)
    }

    BuildDownloadPage() {
        pg := this.NewPage("download")
        this.AddSection(pg, "下载来源", 0)
        this.AddLabel(pg, "URL、Metalink 文件路径（多个 URL 表示 Mirrors，每行一个）", 0, 26)
        this.AddEdit(pg, "sources", 0, 48, 558, 84, "", "+Multi +WantReturn +VScroll")
        this.AddFileField(pg, "out", "保存为（留空则从 URL 推断文件名）", 0, 144, 474, "save")
        this.AddFileField(pg, "extract", "下载后解压到（可选）", 0, 198, 474, "folder")

        this.AddSection(pg, "连接、校验与解压", 252)
        this.AddLabel(pg, "连接数（-n）", 0, 278)
        this.AddEdit(pg, "connections", 0, 300, 110)
        this.AddLabel(pg, "分块大小 MB", 124, 278)
        this.AddEdit(pg, "chunk", 124, 300, 110)
        this.AddLabel(pg, "SHA-256（可选）", 248, 278)
        this.AddEdit(pg, "sha256", 248, 300, 310)
        this.AddCheck(pg, "auto", "自动提升连接数（--auto）", 0, 336, 245)
        this.AddCheck(pg, "discover", "发现镜像（--discover，单来源）", 248, 336, 280)
        this.AddLabel(pg, "解压密码（-p，仅自动解压加密归档时使用）", 0, 368)
        this.AddEdit(pg, "password", 0, 390, 266, 0, "", "Password")
        this.AddHint(pg, "-n 连接数留空时为 8（--auto 上限 64）；--chunk 分块单位为 MB，留空使用 cram 默认值。`n"
            . "--discover 只对单个来源生效；Metalink 会自动提供镜像与 SHA-256。", 0, 426, 558, 42)
    }

    BuildMountPage() {
        pg := this.NewPage("mount")
        this.AddLabel(pg, "挂载操作", 0, 0)
        this.AddCombo(pg, "mode", 0, 22, 330, [
            "挂载归档（默认）",
            "挂载并运行自检（--selftest）",
            "恢复已记住的挂载（--restore）",
            "列出已记住的挂载（--list）",
            "忘记一个挂载（--forget）"
        ], 1, ObjBindMethod(this, "UpdateMountUi"))

        this.AddSection(pg, "归档与挂载点", 62)
        this.AddFileField(pg, "archive", "归档文件", 0, 88, 474, "cram")
        this.AddFileField(pg, "dir", "挂载目录", 0, 142, 474, "folder")
        this.AddLabel(pg, "归档密码（-p，可选）", 0, 196)
        this.AddEdit(pg, "password", 0, 218, 266, 0, "", "Password")

        this.AddSection(pg, "挂载选项", 258)
        this.AddCheck(pg, "writable", "写入内容另存为覆盖层（--writable）", 0, 284, 270)
        this.AddCheck(pg, "remember", "记住挂载以便恢复（--remember）", 280, 284, 278)
        this.AddHint(pg, "普通挂载和 --restore 会一直运行，直到点击底部“停止”。停止后可能留下挂载文件夹；再次挂载若提示，请先删除它。`n"
            . "--writable 不会修改原归档；写入内容保存在挂载文件夹中。带密码的挂载不会被 --remember 记录。`n"
            . "“忘记挂载”只删除恢复记录，不改文件夹；“列出/恢复”不需要归档与挂载目录。", 0, 320, 558, 88)
    }

    BuildDedupPage() {
        pg := this.NewPage("dedup")
        this.AddSection(pg, "扫描范围", 0)
        this.AddLabel(pg, "文件夹或文件（每行一个）", 0, 26)
        this.AddButton(pg, "添加文件夹…", 326, 24, 108, 23, (*) => this.AddPathsDialog(pg.ctl["sources"], true))
        this.AddButton(pg, "添加文件…", 442, 24, 116, 23, (*) => this.AddPathsDialog(pg.ctl["sources"], false))
        this.AddEdit(pg, "sources", 0, 48, 558, 78, "", "+Multi +WantReturn +VScroll")

        this.AddSection(pg, "查重规则", 140)
        this.AddLabel(pg, "最小大小（字节）", 0, 166)
        this.AddEdit(pg, "minSize", 0, 188, 150)
        this.AddLabel(pg, "照片距离（0–15）", 170, 166)
        this.AddCombo(pg, "distance", 170, 188, 112, [
            "0", "1", "2", "3", "4", "5", "6", "7",
            "8", "9", "10", "11", "12", "13", "14", "15"
        ], 9)
        this.AddCheck(pg, "similar", "启用相似图片（--similar）", 296, 190, 262, false, ObjBindMethod(this, "UpdateDedupUi"))
        this.AddCheck(pg, "json", "只输出 JSON（--json，不执行回收）", 0, 224, 330, false, ObjBindMethod(this, "OnDedupJsonChange"))

        this.AddSection(pg, "回收空间（默认只报告，不修改文件）", 256)
        this.AddCheck(pg, "link", "用硬链接替换副本（--link）", 0, 282, 262, false, ObjBindMethod(this, "UpdateDedupUi"))
        this.AddCheck(pg, "quarantine", "把多余副本移入隔离目录（--quarantine）", 268, 282, 290, false, ObjBindMethod(this, "UpdateDedupUi"))
        this.AddFileField(pg, "quarantineDir", "隔离目录（移动后的文件保存在这里）", 0, 310, 474, "folder")
        this.AddLabel(pg, "保留策略（--keep）", 0, 369)
        this.AddCombo(pg, "keep", 0, 391, 210, [
            "默认（最短路径 shortest）",
            "保留最早修改的（oldest）",
            "保留最先扫描到的（first）"
        ])
        this.AddCheck(pg, "apply", "实际执行更改（--apply；不勾选只预览计划）", 226, 393, 332, false, ObjBindMethod(this, "UpdateDedupUi"))
        this.AddHint(pg, "默认只扫描并报告。--link 和 --quarantine 可同时使用，但先只显示计划；只有勾选 --apply 才真正修改磁盘。`n"
            . "cram 不会删除文件。硬链接会保留每个路径；隔离会把多余副本移动到指定目录。", 0, 431, 558, 46)
    }

    BuildRecoveryPage() {
        pg := this.NewPage("recovery")
        this.AddLabel(pg, "操作", 0, 0)
        this.AddCombo(pg, "mode", 0, 22, 330, [
            "创建冗余旁路文件（create）",
            "校验文件与旁路（verify）",
            "修复损坏文件（repair）"
        ], 1, ObjBindMethod(this, "UpdateRecoveryUi"))

        this.AddSection(pg, "文件", 65)
        this.AddFileField(pg, "file", "数据文件（必须已有对应的 .cramrec 旁路时才能校验/修复）", 0, 91, 474, "open")

        this.AddSection(pg, "恢复参数", 153)
        this.AddLabel(pg, "冗余比例（%，仅创建，默认 10）", 0, 179)
        this.AddEdit(pg, "redundancy", 0, 201, 160, 0, "10", "Number")
        this.AddCheck(pg, "inPlace", "原地覆盖原文件（--in-place，仅修复）", 190, 203, 368, false, ObjBindMethod(this, "OnRecoveryInPlaceChange"))
        this.AddFileField(pg, "out", "修复后输出到（留空写 <原文件>.repaired；仅修复）", 0, 236, 474, "save")
        this.AddHint(pg, "create 生成 .cramrec 旁路；verify 只读校验；repair 默认写出 <文件>.repaired，额外占用约 10%。`n"
            . "--in-place 会覆盖原文件，请先确认旁路可用且有备份。", 0, 290, 558, 58)
    }

    BuildSignPage() {
        pg := this.NewPage("sign")
        this.AddSection(pg, "签名对象", 0)
        this.AddFileField(pg, "file", "要签名的文件", 0, 26, 474, "open")
        this.AddFileField(pg, "keyfile", "Ed25519 私钥文件", 0, 80, 474, "key")
        this.AddHint(pg, "会写出 <文件>.cramsig 作为独立签名旁路文件。签名不会修改被签名的文件。`n"
            . "私钥用于创建签名，请只从可信位置选择并妥善保管；不要把它当作公钥分享。", 0, 136, 558, 42)
    }

    BuildVerifyPage() {
        pg := this.NewPage("verify")
        this.AddSection(pg, "验证对象", 0)
        this.AddFileField(pg, "file", "要验证的文件（旁边应有 .cramsig）", 0, 26, 474, "open")
        this.AddLabel(pg, "固定签名者公钥（--key，可选，64 位十六进制）", 0, 80)
        this.AddEdit(pg, "pubkey", 0, 102, 558)
        this.AddHint(pg, "省略 --key 只证明文件自签名后未改变，不证明签名者身份。若要验证是谁签的，请固定公钥。`n"
            . "成功后 cram 会输出签名者公钥与 BLAKE3 文件哈希。", 0, 140, 558, 42)
    }

    BuildKeygenPage() {
        pg := this.NewPage("keygen")
        this.AddSection(pg, "生成密钥", 0)
        this.AddFileField(pg, "keyfile", "新的私钥文件（不能已存在）", 0, 26, 474, "save")
        this.AddHint(pg, "cram keygen 会拒绝覆盖已有密钥文件。成功运行后，右侧输出会显示公开密钥（public key）。`n"
            . "公开密钥用于让其他人通过 --key 固定你的签名；私钥文件必须保密。", 0, 82, 558, 42)
    }

    BuildSfxPage() {
        pg := this.NewPage("sfx")
        this.AddSection(pg, "输入与输出", 0)
        this.AddFileField(pg, "payload", "输入归档（必须是 .cram）", 0, 26, 474, "cram")
        this.AddFileField(pg, "out", "输出的自解压程序（通常为 .exe）", 0, 80, 474, "save")
        this.AddCheck(pg, "overwrite", "覆写已存在的输出文件（--overwrite）", 0, 133, 350)
        this.AddHint(pg, "自解压程序由 cram.exe 调用同目录的 cram-extract.exe 生成；后端目录缺少该存根时会失败。`n"
            . "输出已存在时必须在界面中勾选覆写。", 0, 169, 558, 42)
    }

    BuildShellPage() {
        pg := this.NewPage("shell")
        this.AddLabel(pg, "资源管理器右键菜单操作", 0, 0)
        this.AddCombo(pg, "action", 0, 22, 330, [
            "查看状态（status）",
            "安装（install）",
            "移除（uninstall）"
        ])
        this.AddHint(pg, "仅 Windows。安装/移除只写当前用户（HKCU）下的资源管理器上下文菜单注册项，不需要管理员权限。`n"
            . "该功能依赖 cram.exe 同目录的 cram_shell.dll；不会改变文件关联，也不会修改系统级菜单。", 0, 66, 558, 46)
    }

    BuildUpdatePage() {
        pg := this.NewPage("update")
        this.AddLabel(pg, "更新方式", 0, 0)
        this.AddCombo(pg, "mode", 0, 22, 360, [
            "检查可用更新（--check，不修改文件）",
            "下载、校验并安装最新版本",
            "强制重新安装当前版本（--force）"
        ])
        this.AddHint(pg, "更新会从 GitHub 下载官方发布版，校验官方 SHA-256，并替换当前 cram.exe。`n"
            . "“检查更新”不会改动任何文件。安装/强制重装会修改后端程序，请确认目标目录可写。", 0, 66, 558, 46)
    }

    BuildDiagPage() {
        pg := this.NewPage("diag")
        this.AddLabel(pg, "诊断操作", 0, 0)
        this.AddCombo(pg, "action", 0, 22, 360, [
            "查看状态（status）",
            "开启详细记录（on）",
            "关闭详细记录（off）",
            "生成诊断报告（report）",
            "显示报告目录（where）"
        ], 1, ObjBindMethod(this, "UpdateDiagUi"))
        this.AddCheck(pg, "fullPaths", "报告中包含真实文件与文件夹路径（--full-paths）", 0, 62, 440)
        this.AddHint(pg, "诊断报告只写入本机，不会发送到任何地方。默认用形状描述路径；--full-paths 会包含真实文件名，分享前请先阅读。`n"
            . "详细记录默认关闭，开启后会有少量性能开销；复现问题后关闭记录并生成报告即可。", 0, 96, 558, 48)
    }

    BuildAboutPage() {
        pg := this.NewPage("about")
        this.AddSection(pg, "后端程序", 0)
        this.AddLabel(pg, "cram 程序目录（含 cram.exe；可直接粘贴，支持中文与空格）", 0, 26)
        this.AddEdit(pg, "cramDir", 0, 48, 472, 0, this.BackendDir())
        this.AddButton(pg, "选择目录…", 480, 48, 78, 23, (*) => this.ChooseBackendDirectory())

        this.applyDirBtn := this.AddButton(pg, "应用此目录", 0, 82, 122, 25, (*) => this.ApplyBackendDirectory())
        pg.ctl["applyDirBtn"] := this.applyDirBtn
        this.AddButton(pg, "选择 cram.exe…", 128, 82, 150, 25, (*) => this.ChooseBackendExe())
        this.AddButton(pg, "运行 --version", 284, 82, 132, 25, (*) => this.RunVersion())
        this.AddButton(pg, "打开程序目录", 422, 82, 136, 25, (*) => this.OpenBackendFolder())

        this.aboutVersionLabel := this.AddText(pg, "版本：点击“运行 --version”验证后端", 0, 116, 558, 20, "s9 c6B7280")
        this.aboutComponentsLabel := this.AddText(pg, "", 0, 140, 558, 42, "s9 c6B7280")

        this.AddSection(pg, "应用", 204)
        this.AddHint(pg, "Cram 桌面控制台 " APP_VERSION "  ·  AutoHotkey v2 原生界面`n`n"
            . "本程序是 cram " TARGET_CRAM_VERSION " 的图形外壳，覆盖归档、传输、挂载、去重、冗余恢复、签名、自解压、资源管理器菜单、更新与诊断。`n`n"
            . "后端目录保存在本程序同目录的 CramGUI.ini（UTF-8）。可以点“选择目录…”浏览，或在路径框直接输入/粘贴后点“应用此目录”；路径可以包含中文和空格。密码不会写入设置或日志，命令预览与运行日志会把 -p / --encrypt 的值显示为圆点。`n`n"
            . "输入框中的相对路径按本程序的工作目录解析；建议用文件选择器或粘贴绝对路径。", 0, 228, 558, 172, "s9 c4B5563")
    }

    ; ---------------------------------------------------------------- dynamic controls

    UpdateDedupUi() {
        if !this.pages.Has("dedup")
            return
        ctl := this.pages["dedup"].ctl
        isJson := ctl["json"].Value
        ctl["link"].Enabled := !isJson
        ctl["quarantine"].Enabled := !isJson
        ctl["apply"].Enabled := !isJson
        ctl["keep"].Enabled := !isJson
        qEnabled := !isJson && ctl["quarantine"].Value
        ctl["quarantineDir"].Enabled := qEnabled
        ctl["quarantineDir_browse"].Enabled := qEnabled
        ctl["distance"].Enabled := ctl["similar"].Value
    }

    OnDedupJsonChange() {
        ctl := this.pages["dedup"].ctl
        if ctl["json"].Value {
            ctl["link"].Value := 0
            ctl["quarantine"].Value := 0
            ctl["apply"].Value := 0
        }
        this.UpdateDedupUi()
    }

    UpdateMountUi() {
        if !this.pages.Has("mount")
            return
        ctl := this.pages["mount"].ctl
        mode := ctl["mode"].Value
        mountMode := (mode = 1 || mode = 2)
        dirMode := mountMode || mode = 5
        for key in ["archive", "archive_browse", "password", "writable", "remember"]
            ctl[key].Enabled := mountMode
        for key in ["dir", "dir_browse"]
            ctl[key].Enabled := dirMode
    }

    UpdateRecoveryUi() {
        if !this.pages.Has("recovery")
            return
        ctl := this.pages["recovery"].ctl
        mode := ctl["mode"].Value
        createMode := mode = 1
        repairMode := mode = 3
        ctl["redundancy"].Enabled := createMode
        ctl["inPlace"].Enabled := repairMode
        if !repairMode
            ctl["inPlace"].Value := 0
        outEnabled := repairMode && !ctl["inPlace"].Value
        ctl["out"].Enabled := outEnabled
        ctl["out_browse"].Enabled := outEnabled
    }

    OnRecoveryInPlaceChange() {
        this.UpdateRecoveryUi()
    }

    UpdateDiagUi() {
        if !this.pages.Has("diag")
            return
        ctl := this.pages["diag"].ctl
        ctl["fullPaths"].Enabled := ctl["action"].Value = 4
    }

    ; ---------------------------------------------------------------- value helpers

    CleanPath(v) {
        v := Trim(v, " `t`r`n")
        if (StrLen(v) >= 2 && SubStr(v, 1, 1) = Chr(34) && SubStr(v, -1, 1) = Chr(34))
            v := Trim(SubStr(v, 2, StrLen(v) - 2), " `t`r`n")
        return v
    }

    ParsePathList(text) {
        out := []
        for line in StrSplit(StrReplace(StrReplace(text, "`r`n", "`n"), "`r", "`n"), "`n") {
            p := this.CleanPath(line)
            if (p != "")
                out.Push(p)
        }
        return out
    }

    ReqText(pg, key, label) {
        v := Trim(pg.ctl[key].Value)
        if (v = "")
            throw ValueError("请填写“" label "”。")
        return v
    }

    ReqPath(pg, key, label) {
        v := this.CleanPath(pg.ctl[key].Value)
        if (v = "")
            throw ValueError("请填写“" label "”。")
        return v
    }

    OptPath(pg, key) {
        return this.CleanPath(pg.ctl[key].Value)
    }

    ReqExistingPath(pg, key, label) {
        p := this.ReqPath(pg, key, label)
        if !FileExist(p)
            throw ValueError(label "不存在：`n" p)
        return this.AbsolutePath(p)
    }

    OptExistingPath(pg, key, label) {
        p := this.OptPath(pg, key)
        if (p != "" && !FileExist(p))
            throw ValueError(label "不存在：`n" p)
        return (p = "" ? "" : this.AbsolutePath(p))
    }

    UIntOptional(pg, key, label, min, max) {
        v := Trim(pg.ctl[key].Value)
        if (v = "")
            return ""
        if (!RegExMatch(v, "^\d+$") || StrLen(v) > 15)
            throw ValueError(label "必须是 " min " 到 " max " 之间的整数。")
        n := Integer(v)
        if (n < min || n > max)
            throw ValueError(label "必须是 " min " 到 " max " 之间的整数。")
        return String(n)
    }

    LevelFlag(index) {
        switch index {
            case 1: return "--auto"
            case 2: return "--fast"
            case 3: return "--small"
            case 4: return "--tiny"
            case 5: return "--store"
        }
        throw ValueError("未知的压缩级别。")
    }

    JpegFlag(index) {
        switch index {
            case 1: return ""
            case 2: return "--recompress"
            case 3: return "--no-recompress"
        }
        throw ValueError("未知的 JPEG 选项。")
    }

    SolidFlag(index) {
        switch index {
            case 1: return ""
            case 2: return "--solid"
            case 3: return "--no-solid"
        }
        throw ValueError("未知的 Solid 选项。")
    }

    IsCreatableTarget(path) {
        name := StrLower(path)
        for ext in [".tar.bz2", ".tar.lz4", ".tar.gz", ".tar.xz", ".tar.zst", ".tar.br",
                    ".tar", ".cram", ".zip", ".7z", ".tgz", ".txz", ".tzst", ".tbz2", ".tbz"]
        {
            if (SubStr(name, -StrLen(ext)) = ext)
                return true
        }
        return false
    }

    IsEncryptNamesTarget(path) {
        return (StrLower(SubStr(path, -5)) = ".cram" || StrLower(SubStr(path, -3)) = ".7z")
    }

    EnsureNotSamePath(a, b, label) {
        if (StrLower(this.AbsolutePath(a)) = StrLower(this.AbsolutePath(b)))
            throw ValueError(label)
    }

    ; ---------------------------------------------------------------- command construction

    BuildCommand(pageId) {
        if !this.pages.Has(pageId)
            throw ValueError("未知操作页面：" pageId)
        switch pageId {
            case "create": return this.BuildCreateCommand(this.pages[pageId])
            case "extract": return this.BuildExtractCommand(this.pages[pageId])
            case "list": return this.BuildReadCommand(this.pages[pageId], "l")
            case "test": return this.BuildReadCommand(this.pages[pageId], "t")
            case "convert": return this.BuildConvertCommand(this.pages[pageId])
            case "download": return this.BuildDownloadCommand(this.pages[pageId])
            case "mount": return this.BuildMountCommand(this.pages[pageId])
            case "dedup": return this.BuildDedupCommand(this.pages[pageId])
            case "recovery": return this.BuildRecoveryCommand(this.pages[pageId])
            case "sign": return this.BuildSignCommand(this.pages[pageId])
            case "verify": return this.BuildVerifyCommand(this.pages[pageId])
            case "keygen": return this.BuildKeygenCommand(this.pages[pageId])
            case "sfx": return this.BuildSfxCommand(this.pages[pageId])
            case "shell": return this.BuildShellCommand(this.pages[pageId])
            case "update": return this.BuildUpdateCommand(this.pages[pageId])
            case "diag": return this.BuildDiagCommand(this.pages[pageId])
            case "about": return ["--version"]
        }
        throw ValueError("该页面没有可执行命令。")
    }

    BuildCreateCommand(pg) {
        ctl := pg.ctl
        archive := this.ReqPath(pg, "archive", "目标归档")
        if !this.IsCreatableTarget(archive)
            throw ValueError("目标扩展名不是 cram 可创建的格式。支持 .cram、.zip、.7z 和 .tar 系扩展名。")
        overwrite := ctl["overwrite"].Value
        if (FileExist(archive) && !overwrite)
            throw ValueError("目标归档已存在。请勾选“覆写已存在的目标归档”后再执行。")

        inputs := this.ParsePathList(ctl["inputs"].Value)
        if (inputs.Length = 0)
            throw ValueError("请至少添加一个输入文件或文件夹。")
        resolved := []
        for p in inputs {
            if !FileExist(p)
                throw ValueError("输入路径不存在：`n" p)
            resolved.Push(this.AbsolutePath(p))
        }

        pw := ctl["password"].Value
        encryptNames := ctl["encryptNames"].Value
        if encryptNames {
            if (pw = "")
                throw ValueError("使用“隐藏归档内的文件名”时必须填写加密密码。")
            if !this.IsEncryptNamesTarget(archive)
                throw ValueError("--encrypt-names 只适用于 .7z 和 .cram 目标。")
        }

        args := ["a", archive]
        if (pw != "")
            args.Push("-p", pw)
        args.Push(this.LevelFlag(ctl["level"].Value))
        jpeg := this.JpegFlag(ctl["jpeg"].Value)
        if (jpeg != "")
            args.Push(jpeg)
        solid := this.SolidFlag(ctl["solid"].Value)
        if (solid != "")
            args.Push(solid)
        if encryptNames
            args.Push("--encrypt-names")
        if overwrite
            args.Push("--overwrite")
        args.Push("--")
        for p in resolved
            args.Push(p)
        return args
    }

    BuildReadCommand(pg, verb) {
        archive := this.ReqExistingPath(pg, "archive", "归档文件")
        args := [verb, archive]
        pw := pg.ctl["password"].Value
        if (pw != "")
            args.Push("-p", pw)
        return args
    }

    BuildExtractCommand(pg) {
        archive := this.ReqExistingPath(pg, "archive", "归档文件")
        dest := this.OptPath(pg, "dest")
        args := ["x", archive]
        if (dest != "")
            args.Push("-o", dest)
        pw := pg.ctl["password"].Value
        if (pw != "")
            args.Push("-p", pw)
        if pg.ctl["skip"].Value
            args.Push("--skip")
        return args
    }

    BuildConvertCommand(pg) {
        ctl := pg.ctl
        source := this.ReqExistingPath(pg, "source", "源归档")
        dest := this.ReqPath(pg, "dest", "目标归档")
        if !this.IsCreatableTarget(dest)
            throw ValueError("目标扩展名不是 cram 可创建的格式。支持 .cram、.zip、.7z 和 .tar 系扩展名。")
        this.EnsureNotSamePath(source, dest, "源归档和目标归档不能是同一个文件。")
        overwrite := ctl["overwrite"].Value
        if (FileExist(dest) && !overwrite)
            throw ValueError("目标归档已存在。请勾选“覆写已存在的目标”后再执行。")

        srcPw := ctl["sourcePassword"].Value
        dstPw := ctl["destPassword"].Value
        encryptNames := ctl["encryptNames"].Value
        if encryptNames {
            if (dstPw = "")
                throw ValueError("使用“隐藏目标文件名”时必须填写目标加密密码。")
            if !this.IsEncryptNamesTarget(dest)
                throw ValueError("--encrypt-names 只适用于 .7z 和 .cram 目标。")
        }

        args := ["conv", source, dest]
        if (srcPw != "")
            args.Push("-p", srcPw)
        if (dstPw != "")
            args.Push("--encrypt", dstPw)
        args.Push(this.LevelFlag(ctl["level"].Value))
        jpeg := this.JpegFlag(ctl["jpeg"].Value)
        if (jpeg != "")
            args.Push(jpeg)
        solid := this.SolidFlag(ctl["solid"].Value)
        if (solid != "")
            args.Push(solid)
        if encryptNames
            args.Push("--encrypt-names")
        if overwrite
            args.Push("--overwrite")
        return args
    }

    BuildDownloadCommand(pg) {
        ctl := pg.ctl
        sources := this.ParsePathList(ctl["sources"].Value)
        if (sources.Length = 0)
            throw ValueError("请至少填写一个下载 URL 或 Metalink 文件路径。")
        if (ctl["discover"].Value && sources.Length != 1)
            throw ValueError("--discover 只能配合单个 URL/Metalink 使用；多个 URL 本身已是一组镜像。")

        args := ["dl"]
        for s in sources
            args.Push(s)
        out := this.OptPath(pg, "out")
        if (out != "")
            args.Push("-o", out)
        extract := this.OptPath(pg, "extract")
        if (extract != "")
            args.Push("--extract", extract)
        conns := this.UIntOptional(pg, "connections", "连接数（-n）", 1, 1024)
        if (conns != "")
            args.Push("-n", conns)
        chunk := this.UIntOptional(pg, "chunk", "分块大小（--chunk）", 1, 1048576)
        if (chunk != "")
            args.Push("--chunk", chunk)
        sha := Trim(ctl["sha256"].Value)
        if (sha != "") {
            if !RegExMatch(sha, "^[0-9A-Fa-f]{64}$")
                throw ValueError("SHA-256 必须是 64 位十六进制字符串。")
            args.Push("--sha256", StrLower(sha))
        }
        if ctl["discover"].Value
            args.Push("--discover")
        if ctl["auto"].Value
            args.Push("--auto")
        pw := ctl["password"].Value
        if (pw != "")
            args.Push("-p", pw)
        return args
    }

    BuildMountCommand(pg) {
        ctl := pg.ctl
        mode := ctl["mode"].Value
        if (mode = 3)
            return ["mount", "--restore"]
        if (mode = 4)
            return ["mount", "--list"]
        if (mode = 5) {
            dir := this.ReqPath(pg, "dir", "要忘记的挂载目录")
            return ["mount", "--forget", dir]
        }

        archive := this.ReqExistingPath(pg, "archive", "归档文件")
        dir := this.ReqPath(pg, "dir", "挂载目录")
        args := ["mount"]
        if (ctl["writable"].Value)
            args.Push("--writable")
        if (ctl["remember"].Value)
            args.Push("--remember")
        if (mode = 2)
            args.Push("--selftest")
        pw := ctl["password"].Value
        if (pw != "")
            args.Push("-p", pw)
        args.Push(archive, dir)
        return args
    }

    BuildDedupCommand(pg) {
        ctl := pg.ctl
        roots := this.ParsePathList(ctl["sources"].Value)
        if (roots.Length = 0)
            throw ValueError("请至少添加一个要扫描的文件夹或文件。")
        resolved := []
        for p in roots {
            if !FileExist(p)
                throw ValueError("扫描路径不存在：`n" p)
            resolved.Push(this.AbsolutePath(p))
        }
        isJson := ctl["json"].Value
        if (isJson && (ctl["link"].Value || ctl["quarantine"].Value || ctl["apply"].Value))
            throw ValueError("--json 只输出扫描报告，不能与 --link / --quarantine / --apply 同时使用。")

        args := ["dedup"]
        for p in resolved
            args.Push(p)
        minSize := this.UIntOptional(pg, "minSize", "最小文件大小", 0, 999999999999)
        if (minSize != "")
            args.Push("--min-size", minSize)
        if ctl["similar"].Value {
            args.Push("--similar")
            dist := ctl["distance"].Text
            if (!RegExMatch(dist, "^\d+$") || Integer(dist) < 0 || Integer(dist) > 15)
                throw ValueError("照片距离必须是 0 到 15 的整数。")
            args.Push("--similar-distance", dist)
        }
        if isJson
            args.Push("--json")

        if ctl["link"].Value
            args.Push("--link")
        quarantine := ctl["quarantine"].Value
        if quarantine {
            qdir := this.ReqPath(pg, "quarantineDir", "隔离目录")
            args.Push("--quarantine", qdir)
        }
        if ctl["apply"].Value {
            if (!ctl["link"].Value && !quarantine)
                throw ValueError("勾选“实际执行更改”前，请先选择 --link 或 --quarantine。")
            args.Push("--apply")
        }
        if (!isJson && ctl["keep"].Value > 1) {
            switch ctl["keep"].Value {
                case 2: args.Push("--keep", "oldest")
                case 3: args.Push("--keep", "first")
            }
        }
        return args
    }

    BuildRecoveryCommand(pg) {
        ctl := pg.ctl
        mode := ctl["mode"].Value
        file := this.ReqExistingPath(pg, "file", "数据文件")
        args := ["rec"]
        if (mode = 1) {
            args.Push("create", file)
            r := Trim(ctl["redundancy"].Value)
            if (r != "") {
                if (!RegExMatch(r, "^\d+(\.\d+)?$") || Number(r) < 1 || Number(r) > 100)
                    throw ValueError("冗余比例必须是 1 到 100 之间的百分比（可带小数）。")
                args.Push("-r", r)
            }
            return args
        }
        if (mode = 2) {
            args.Push("verify", file)
            return args
        }
        args.Push("repair", file)
        if (ctl["inPlace"].Value) {
            args.Push("--in-place")
        } else {
            out := this.OptPath(pg, "out")
            if (out != "")
                args.Push("-o", out)
        }
        return args
    }

    BuildSignCommand(pg) {
        file := this.ReqExistingPath(pg, "file", "要签名的文件")
        keyfile := this.ReqExistingPath(pg, "keyfile", "Ed25519 私钥文件")
        return ["sign", file, "-k", keyfile]
    }

    BuildVerifyCommand(pg) {
        file := this.ReqExistingPath(pg, "file", "要验证的文件")
        args := ["verify", file]
        key := Trim(pg.ctl["pubkey"].Value)
        if (key != "") {
            if !RegExMatch(key, "^[0-9A-Fa-f]{64}$")
                throw ValueError("固定公钥必须是 64 位十六进制字符串。")
            args.Push("--key", StrLower(key))
        }
        return args
    }

    BuildKeygenCommand(pg) {
        keyfile := this.ReqPath(pg, "keyfile", "新的私钥文件")
        if FileExist(keyfile)
            throw ValueError("该密钥文件已存在。cram keygen 不会覆盖已有密钥，请换一个文件名。")
        return ["keygen", keyfile]
    }

    BuildSfxCommand(pg) {
        payload := this.ReqExistingPath(pg, "payload", "输入归档")
        if (StrLower(SubStr(payload, -5)) != ".cram")
            throw ValueError("make-sfx 的输入必须是 .cram 归档。")
        out := this.ReqPath(pg, "out", "输出文件")
        overwrite := pg.ctl["overwrite"].Value
        if (FileExist(out) && !overwrite)
            throw ValueError("输出文件已存在。请勾选“覆写已存在的输出文件”后再执行。")
        SplitPath(this.cramExe, , &dir)
        if !FileExist(dir "\cram-extract.exe")
            throw ValueError("后端目录缺少 cram-extract.exe，无法生成自解压程序。`n" dir "\cram-extract.exe")
        args := ["make-sfx", payload, out]
        if overwrite
            args.Push("--overwrite")
        return args
    }

    BuildShellCommand(pg) {
        switch pg.ctl["action"].Value {
            case 1: return ["shell", "status"]
            case 2: return ["shell", "install"]
            case 3: return ["shell", "uninstall"]
        }
        throw ValueError("未知的资源管理器菜单操作。")
    }

    BuildUpdateCommand(pg) {
        switch pg.ctl["mode"].Value {
            case 1: return ["update", "--check"]
            case 2: return ["update"]
            case 3: return ["update", "--force"]
        }
        throw ValueError("未知的更新方式。")
    }

    BuildDiagCommand(pg) {
        args := ["diag"]
        switch pg.ctl["action"].Value {
            case 1: args.Push("status")
            case 2: args.Push("on")
            case 3: args.Push("off")
            case 4:
                args.Push("report")
                if pg.ctl["fullPaths"].Value
                    args.Push("--full-paths")
            case 5: args.Push("where")
        }
        return args
    }

    ApplyGlobalArgs(args, pageId := "") {
        out := args.Clone()
        if (pageId = "")
            pageId := this.currentPage
        if (this.SupportsGlobalDiag(pageId) && this.diagChk.Value) {
            out.Push("--diag-report")
            if this.fullChk.Value
                out.Push("--full-paths")
        }
        return out
    }

    ; ---------------------------------------------------------------- preview / logging

    RefreshPreview() {
        if (this.currentPage = "" || !this.HasProp("previewEdit"))
            return
        try {
            args := this.ApplyGlobalArgs(this.BuildCommand(this.currentPage), this.currentPage)
            this.previewEdit.Value := this.FormatCommandLine(this.cramExe, this.MaskArgs(args))
        } catch Error as e {
            this.previewEdit.Value := "（待填写） " e.Message
        }
    }

    MaskArgs(args) {
        masked := args.Clone()
        Loop masked.Length {
            i := A_Index
            if ((masked[i] = "-p" || masked[i] = "--encrypt") && i < masked.Length)
                masked[i + 1] := "•••"
        }
        return masked
    }

    QuoteArg(s) {
        s := String(s)
        quote := Chr(34)
        backslash := Chr(92)
        out := quote
        slashes := 0
        Loop StrLen(s) {
            ch := SubStr(s, A_Index, 1)
            if (ch = backslash) {
                slashes += 1
            } else if (ch = quote) {
                out .= this.RepeatStr(backslash, slashes * 2 + 1) . quote
                slashes := 0
            } else {
                if (slashes > 0) {
                    out .= this.RepeatStr(backslash, slashes)
                    slashes := 0
                }
                out .= ch
            }
        }
        if (slashes > 0)
            out .= this.RepeatStr(backslash, slashes * 2)
        return out . quote
    }

    RepeatStr(s, n) {
        out := ""
        Loop n
            out .= s
        return out
    }

    FormatCommandLine(exe, args) {
        line := this.QuoteArg(exe)
        for a in args
            line .= " " this.QuoteArg(a)
        return line
    }

    AppendLog(text) {
        this.logText .= text
        this.RefreshLog()
    }

    RefreshLog() {
        if !this.HasProp("logEdit")
            return
        this.logEdit.Value := this.logText
        try {
            DllCall("SendMessageW", "Ptr", this.logEdit.Hwnd, "UInt", 0x00B1, "Ptr", -1, "Ptr", -1)
            DllCall("PostMessageW", "Ptr", this.logEdit.Hwnd, "UInt", 0x0115, "Ptr", 7, "Ptr", 0)
        }
    }

    ClearLog() {
        if this.job.running {
            this.Notify("任务正在运行。请等待完成或先停止任务，再清空输出。", "暂时不能清空", "Iconi")
            return
        }
        this.logText := ""
        this.RefreshLog()
    }

    CopyCommand() {
        try {
            args := this.ApplyGlobalArgs(this.BuildCommand(this.currentPage), this.currentPage)
            cmd := this.FormatCommandLine(this.cramExe, this.MaskArgs(args))
            A_Clipboard := cmd
            if !this.job.running
                this.SetStatus("idle", "已复制命令（密码显示为 •••）")
        } catch Error as e {
            this.Notify("无法生成要复制的命令：`n`n" e.Message, "命令尚未填写完整", "Icon!")
        }
    }

    SaveOutput() {
        if (this.logText = "") {
            this.Notify("当前没有可保存的输出。", "保存输出", "Iconi")
            return
        }
        stamp := FormatTime(A_Now, "yyyyMMdd-HHmmss")
        defaultPath := A_Desktop "\cram-output-" stamp ".txt"
        p := FileSelect("S", defaultPath, "保存运行输出", "文本文件 (*.txt)")
        if !p
            return
        try {
            f := FileOpen(p, "w", "UTF-8")
            f.Write(this.logText)
            f.Close()
            if !this.job.running
                this.SetStatus("success", "输出已保存")
        } catch Error as e {
            this.Notify("保存输出失败：`n" e.Message, "保存输出", "Icon!")
        }
    }

    SetStatus(kind, text) {
        colors := Map("idle", "6B7280", "running", "2457D6", "success", "0F766E", "error", "B91C1C", "warn", "B45309")
        color := colors.Has(kind) ? colors[kind] : "6B7280"
        this.statusLabel.SetFont("s9 c" color, CramGuiApp.FONT)
        this.statusLabel.Text := text
    }

    Notify(text, title := "", icon := "Iconi") {
        if (title = "")
            title := APP_NAME
        MsgBox(text, title, icon)
    }

    ; ---------------------------------------------------------------- execution / confirmation

    RunCurrent() {
        if this.job.running {
            this.Notify("已有任务正在运行。请等待完成，或点击“停止”。", "任务正在运行", "Iconi")
            return
        }
        try {
            base := this.BuildCommand(this.currentPage)
            args := this.ApplyGlobalArgs(base, this.currentPage)
        } catch Error as e {
            this.Notify("请检查输入：`n`n" e.Message, "无法执行", "Icon!")
            return
        }
        if !this.ConfirmCurrent(this.currentPage, args)
            return
        this.StartJob(args)
    }

    ConfirmCurrent(pageId, args) {
        ctl := this.pages[pageId].ctl
        if (pageId = "dedup" && ctl["apply"].Value) {
            actions := ""
            if ctl["link"].Value
                actions .= "• 将重复副本替换为硬链接（每个路径仍保留）`n"
            if ctl["quarantine"].Value
                actions .= "• 将多余副本移动到隔离目录：`n  " this.ReqPath(this.pages[pageId], "quarantineDir", "隔离目录") "`n"
            msg := "这是实际的回收操作，会修改磁盘：`n`n" actions "`n不会删除文件。是否继续？"
            if (MsgBox(msg, APP_NAME, "YesNo Icon?") != "Yes")
                return false
        }

        if (pageId = "recovery") {
            mode := ctl["mode"].Value
            if (mode = 1) {
                file := this.ReqExistingPath(this.pages[pageId], "file", "数据文件")
                if FileExist(file ".cramrec") {
                    msg := "冗余旁路文件已存在，cram 会覆盖它：`n" file ".cramrec`n`n是否继续？"
                    if (MsgBox(msg, APP_NAME, "YesNo Icon?") != "Yes")
                        return false
                }
            } else if (mode = 3 && ctl["inPlace"].Value) {
                file := this.ReqExistingPath(this.pages[pageId], "file", "数据文件")
                msg := "即将用修复结果原地覆盖原文件：`n" file "`n`n请确认旁路文件可用，且其他位置有备份。是否继续？"
                if (MsgBox(msg, APP_NAME, "YesNo Icon?") != "Yes")
                    return false
            }
        }

        if (pageId = "extract" && !ctl["skip"].Value) {
            archive := this.ReqExistingPath(this.pages[pageId], "archive", "归档文件")
            dest := this.OptPath(this.pages[pageId], "dest")
            if (dest = "")
                dest := this.DefaultExtractDir(archive)
            if this.DirHasEntries(dest) {
                msg := "目标文件夹已有内容：`n" dest "`n`ncram 默认会覆盖同名文件。`n若想保留内容一致的文件，请改用 --skip。是否继续？"
                if (MsgBox(msg, APP_NAME, "YesNo Icon?") != "Yes")
                    return false
            }
        }

        if (pageId = "sign") {
            file := args[2]
            if FileExist(file ".cramsig") {
                msg := "签名文件已存在，cram 会覆盖它：`n" file ".cramsig`n`n是否继续？"
                if (MsgBox(msg, APP_NAME, "YesNo Icon?") != "Yes")
                    return false
            }
        }

        if (pageId = "shell" && ctl["action"].Value != 1) {
            action := ctl["action"].Value = 2 ? "安装" : "移除"
            msg := "即将在当前用户（HKCU）范围" action " Cram 的资源管理器右键菜单。`n不会写入系统级注册表，也不需要管理员权限。是否继续？"
            if (MsgBox(msg, APP_NAME, "YesNo Icon?") != "Yes")
                return false
        }

        if (pageId = "update" && ctl["mode"].Value != 1) {
            msg := "更新会下载官方发布版并替换当前后端：`n" this.cramExe "`n`n安装/强制重装会修改后端程序。是否继续？"
            if (MsgBox(msg, APP_NAME, "YesNo Icon?") != "Yes")
                return false
        }
        return true
    }

    DefaultExtractDir(archive) {
        SplitPath(archive, , &dir, , &name)
        lower := StrLower(name)
        for ext in [".tar.gz", ".tar.xz", ".tar.bz2", ".tar.lz4", ".tar.br", ".tar.zst"] {
            if (SubStr(lower, -StrLen(ext)) = ext && StrLen(name) > StrLen(ext))
                return dir "\" SubStr(name, 1, StrLen(name) - StrLen(ext))
        }
        SplitPath(name, , , &stem)
        return dir "\" (stem = "" ? "out" : stem)
    }

    DirHasEntries(dir) {
        if !FileExist(dir)
            return false
        if !InStr(FileExist(dir), "D")
            return false
        for p in [dir "\*", dir "\*.*"] {
            Loop Files, p, "FD"
                return true
        }
        return false
    }

    StartJob(args) {
        maskedCmd := this.FormatCommandLine(this.cramExe, this.MaskArgs(args))
        job := ""
        try {
            job := this.ProcessStart(args)
        } catch Error as e {
            this.AppendLog("`n[启动失败] " e.Message "`n")
            this.SetStatus("error", "启动失败")
            this.Notify("无法启动 cram.exe：`n" e.Message, "启动失败", "Icon!")
            return
        }
        job.pageId := this.currentPage
        job.title := this.pages[this.currentPage].title
        job.cmdMasked := maskedCmd
        job.pending := []
        job.stopped := false
        job.output := ""
        job.lastStatusSec := -1
        this.job := job

        this.AppendLog("`n──────────────── " FormatTime(A_Now, "HH:mm:ss") " · " job.title " ────────────────`n")
        this.AppendLog("$ " maskedCmd "`n")
        this.runBtn.Enabled := false
        this.stopBtn.Enabled := true
        this.UpdateRunningStatus(true)
    }

    ProcessStart(args) {
        cmd := this.FormatCommandLine(this.cramExe, args)
        sa := Buffer(A_PtrSize = 8 ? 24 : 12, 0)
        NumPut("UInt", sa.Size, sa, 0)
        NumPut("UInt", 1, sa, A_PtrSize * 2)
        hRead := 0
        hWrite := 0
        if !DllCall("CreatePipe", "Ptr*", &hRead, "Ptr*", &hWrite, "Ptr", sa.Ptr, "UInt", 0, "Int")
            throw Error("CreatePipe 失败，Win32 错误 " A_LastError)
        DllCall("SetHandleInformation", "Ptr", hRead, "UInt", 1, "UInt", 0)

        cmdSize := StrPut(cmd, "UTF-16")
        cmdBuf := Buffer(cmdSize, 0)
        StrPut(cmd, cmdBuf, "UTF-16")

        x64 := A_PtrSize = 8
        si := Buffer(x64 ? 104 : 68, 0)
        NumPut("UInt", si.Size, si, 0)
        NumPut("UInt", 0x100, si, x64 ? 60 : 44) ; STARTF_USESTDHANDLES
        NumPut("Ptr", 0, si, x64 ? 80 : 56) ; stdin: no console, no input
        NumPut("Ptr", hWrite, si, x64 ? 88 : 60)
        NumPut("Ptr", hWrite, si, x64 ? 96 : 64)
        pi := Buffer(x64 ? 24 : 16, 0)
        ok := DllCall("CreateProcessW", "Ptr", 0, "Ptr", cmdBuf.Ptr, "Ptr", 0, "Ptr", 0,
            "Int", 1, "UInt", 0x08000000, "Ptr", 0, "Ptr", 0, "Ptr", si.Ptr, "Ptr", pi.Ptr, "Int")
        lastErr := A_LastError
        DllCall("CloseHandle", "Ptr", hWrite)
        if !ok {
            DllCall("CloseHandle", "Ptr", hRead)
            throw Error("CreateProcessW 失败，Win32 错误 " lastErr "；请确认 cram.exe 可执行。")
        }
        hProc := NumGet(pi, 0, "Ptr")
        hThread := NumGet(pi, A_PtrSize, "Ptr")
        pid := NumGet(pi, A_PtrSize * 2, "UInt")
        DllCall("CloseHandle", "Ptr", hThread)
        return {
            running: true,
            hProc: hProc,
            pid: pid,
            hRead: hRead,
            started: A_TickCount,
            args: args.Clone()
        }
    }

    PollJob() {
        if !this.job.running
            return
        try {
            this.DrainJob()
        } catch {
            ; A closed pipe while the child exits is normal; status is decided below.
        }
        if (DllCall("WaitForSingleObject", "Ptr", this.job.hProc, "UInt", 0) = 0) {
            try {
                this.DrainJob()
                this.FlushPendingBytes()
            } catch {
            }
            code := 0
            DllCall("GetExitCodeProcess", "Ptr", this.job.hProc, "UInt*", &code)
            this.FinishJob(code, false)
        } else {
            this.UpdateRunningStatus()
        }
    }

    DrainJob() {
        Loop {
            avail := 0
            if !DllCall("PeekNamedPipe", "Ptr", this.job.hRead, "Ptr", 0, "UInt", 0, "Ptr", 0, "UInt*", &avail, "Ptr", 0)
                break
            if (avail = 0)
                break
            want := Min(avail, 65536)
            buf := Buffer(want, 0)
            read := 0
            if !DllCall("ReadFile", "Ptr", this.job.hRead, "Ptr", buf.Ptr, "UInt", want, "UInt*", &read, "Ptr", 0)
                break
            if (read = 0)
                break
            this.DecodeJobBytes(buf, read)
        }
    }

    DecodeJobBytes(buf, read) {
        pending := this.job.pending
        Loop read
            pending.Push(NumGet(buf, A_Index - 1, "UChar"))
        n := pending.Length
        if (n = 0)
            return
        safeLen := n
        leadIdx := 0
        seqLen := 0
        Loop Min(4, n) {
            idx := n - A_Index + 1
            b := pending[idx]
            if (b < 0x80) {
                leadIdx := idx
                seqLen := 1
                break
            }
            if ((b & 0xC0) = 0x80)
                continue
            leadIdx := idx
            seqLen := (b >= 0xF0) ? 4 : (b >= 0xE0) ? 3 : 2
            break
        }
        if (leadIdx > 0 && n - leadIdx + 1 < seqLen)
            safeLen := leadIdx - 1

        if (safeLen > 0) {
            outBuf := Buffer(safeLen, 0)
            Loop safeLen
                NumPut("UChar", pending[A_Index], outBuf, A_Index - 1)
            text := StrGet(outBuf, safeLen, "UTF-8")
            this.AppendJobText(text)
        }
        if (safeLen < n) {
            rest := []
            Loop n - safeLen
                rest.Push(pending[safeLen + A_Index])
            this.job.pending := rest
        } else {
            this.job.pending := []
        }
    }

    FlushPendingBytes() {
        pending := this.job.pending
        if (pending.Length = 0)
            return
        buf := Buffer(pending.Length, 0)
        Loop pending.Length
            NumPut("UChar", pending[A_Index], buf, A_Index - 1)
        this.AppendJobText(StrGet(buf, pending.Length, "UTF-8"))
        this.job.pending := []
    }

    AppendJobText(text) {
        text := StrReplace(text, "`r`n", "`n")
        text := StrReplace(text, "`r", "`n")
        if (text = "")
            return
        this.job.output .= text
        this.logText .= text
        this.RefreshLog()
    }

    UpdateRunningStatus(force := false) {
        if !this.job.running
            return
        sec := Floor((A_TickCount - this.job.started) / 1000)
        if (!force && this.job.lastStatusSec = sec)
            return
        this.job.lastStatusSec := sec
        elapsed := Format("{:02}:{:02}", Floor(sec / 60), Mod(sec, 60))
        if (this.job.args.Length >= 2 && this.job.args[1] = "mount")
            this.SetStatus("running", "● 挂载保持中 · PID " this.job.pid " · " elapsed " · 点击“停止”结束")
        else
            this.SetStatus("running", "● 正在运行 · PID " this.job.pid " · " elapsed)
    }

    StopCurrent() {
        if !this.job.running
            return
        if (DllCall("WaitForSingleObject", "Ptr", this.job.hProc, "UInt", 0) = 0) {
            this.PollJob()
            return
        }
        this.job.stopped := true
        DllCall("TerminateProcess", "Ptr", this.job.hProc, "UInt", 1)
        DllCall("WaitForSingleObject", "Ptr", this.job.hProc, "UInt", 2000)
        try {
            this.DrainJob()
            this.FlushPendingBytes()
        } catch {
        }
        this.FinishJob(1, true)
    }

    FinishJob(code, stopped) {
        job := this.job
        if !job.running
            return
        job.running := false
        job.exitCode := code
        job.wasStopped := stopped
        elapsedMs := A_TickCount - job.started

        if stopped
            this.AppendLog("`n[已停止] 任务由用户终止，用时 " this.FormatDuration(elapsedMs) "。`n")
        else
            this.AppendLog("`n[退出码 " code "] 用时 " this.FormatDuration(elapsedMs) "。`n")

        try DllCall("CloseHandle", "Ptr", job.hRead)
        try DllCall("CloseHandle", "Ptr", job.hProc)
        job.hRead := 0
        job.hProc := 0
        this.runBtn.Enabled := true
        this.stopBtn.Enabled := false

        if stopped
            this.SetStatus("idle", "已停止")
        else if (code = 0) {
            if (job.args.Length >= 1 && (job.args[1] = "--version" || job.args[1] = "version"))
                this.CaptureVersion(job.output)
            this.SetStatus("success", "● 完成 · " this.FormatDuration(elapsedMs))
        } else {
            this.SetStatus("error", "● 失败 · 退出码 " code " · " this.FormatDuration(elapsedMs))
        }
    }

    CaptureVersion(output) {
        if RegExMatch(output, "m)^cram\s+([0-9A-Za-z._-]+)", &m) {
            this.detectedVersion := m[1]
            if this.pages.Has("about")
                this.aboutVersionLabel.Text := "版本：cram " m[1] "（已通过 --version 验证）"
            this.UpdateBackendUi()
        }
    }

    FormatDuration(ms) {
        s := ms / 1000.0
        if (s < 60)
            return Format("{:.1f} 秒", s)
        return Format("{} 分 {:02} 秒", Floor(s / 60), Mod(Floor(s), 60))
    }

    OnEscape() {
        if this.job.running
            this.StopCurrent()
    }

    OnGuiClose() {
        if this.job.running {
            if (MsgBox("当前任务仍在运行。关闭窗口会终止该任务，是否继续？", APP_NAME, "YesNo Icon?") != "Yes")
                return
            this.StopCurrent()
        }
        try this.gui.Destroy()
        ExitApp()
    }

    RunVersion() {
        if this.job.running {
            this.Notify("已有任务正在运行。请先等待完成或停止任务。", "任务正在运行", "Iconi")
            return
        }
        this.StartJob(["--version"])
    }

    OpenBackendFolder() {
        try Run('explorer.exe /select,"' this.cramExe '"')
        catch as e
            this.Notify("无法打开文件夹：`n" e.Message, "打开文件夹", "Icon!")
    }

    static RunSelfTest(outPath := "") {
        if (outPath = "")
            outPath := A_Temp "\cramgui-selftest.txt"
        results := []
        app := ""
        try {
            app := CramGuiApp(false, true)
            testRoot := A_Temp "\CramGUI 自检 " A_TickCount
            DirCreate(testRoot)
            fileA := testRoot "\a file.txt"
            fileB := testRoot "\b.txt"
            dirIn := testRoot "\sub folder"
            DirCreate(dirIn)
            CramGuiApp.TouchFile(fileA)
            CramGuiApp.TouchFile(fileB)
            CramGuiApp.TouchFile(dirIn "\inside.txt")

            srcZip := testRoot "\source archive.zip"
            srcCram := testRoot "\source archive.cram"
            src7z := testRoot "\source archive.7z"
            CramGuiApp.TouchFile(srcZip)
            CramGuiApp.TouchFile(srcCram)
            CramGuiApp.TouchFile(src7z)
            extractDir := testRoot "\extract here"
            newArchive := testRoot "\new archive.zip"
            existingArchive := testRoot "\existing.cram"
            CramGuiApp.TouchFile(existingArchive)
            dest7z := testRoot "\converted output.7z"
            CramGuiApp.TouchFile(dest7z)
            newConvert := testRoot "\converted new.tar.zst"
            qdir := testRoot "\quarantine here"
            unitFile := testRoot "\unit.cram"
            CramGuiApp.TouchFile(unitFile)
            recoveryFile := testRoot "\recovery.bin"
            CramGuiApp.TouchFile(recoveryFile)
            signingFile := testRoot "\sign me.bin"
            keyFile := testRoot "\signing.key"
            existingKey := testRoot "\existing.key"
            CramGuiApp.TouchFile(signingFile)
            CramGuiApp.TouchFile(keyFile)
            CramGuiApp.TouchFile(existingKey)
            outExe := testRoot "\self extract.exe"
            existingExe := testRoot "\existing extract.exe"
            CramGuiApp.TouchFile(existingExe)

            app.diagChk.Value := 0
            app.fullChk.Value := 0
            CramGuiApp.CheckValue(results, "页面总数为 17", app.pages.Count, 17)
            CramGuiApp.CheckValue(results, "导航条目总数为 17", app.navMap.Count, 17)
            CramGuiApp.CheckValue(results, "后端 cram.exe 已定位", FileExist(app.cramExe) ? 1 : 0, 1)
            app.SelectPage("dedup")
            hiddenVisible := 0
            for pid, pageInfo in app.pages {
                if (pid = "dedup")
                    continue
                for testCtl in pageInfo.controls {
                    if testCtl.Visible
                        hiddenVisible += 1
                }
            }
            CramGuiApp.CheckValue(results, "切换页面后旧页面控件全部隐藏", hiddenVisible, 0)
            CramGuiApp.CheckValue(results, "去重页控件数量非零", app.pages["dedup"].controls.Length > 0 ? 1 : 0, 1)

            for i, expectedFlag in ["--auto", "--fast", "--small", "--tiny", "--store"]
                CramGuiApp.CheckValue(results, "压缩级别映射 " i, app.LevelFlag(i), expectedFlag)
            for i, expectedFlag in ["", "--recompress", "--no-recompress"]
                CramGuiApp.CheckValue(results, "JPEG 映射 " i, app.JpegFlag(i), expectedFlag)
            for i, expectedFlag in ["", "--solid", "--no-solid"]
                CramGuiApp.CheckValue(results, "Solid 映射 " i, app.SolidFlag(i), expectedFlag)

            ; ---- create
            app.SelectPage("create")
            ctl := app.pages["create"].ctl
            pw := "P@ss `"word`" 123"
            ctl["archive"].Value := existingArchive
            ctl["inputs"].Value := Chr(34) . fileA . Chr(34) . "`n" . dirIn
            ctl["password"].Value := pw
            ctl["encryptNames"].Value := 1
            ctl["overwrite"].Value := 1
            ctl["level"].Value := 4
            ctl["jpeg"].Value := 2
            ctl["solid"].Value := 3
            CramGuiApp.CheckArgs(results, "创建：全部常用选项", app.BuildCommand("create"),
                ["a", existingArchive, "-p", pw, "--tiny", "--recompress", "--no-solid", "--encrypt-names", "--overwrite", "--",
                 app.AbsolutePath(fileA), app.AbsolutePath(dirIn)])

            ctl["archive"].Value := newArchive
            ctl["inputs"].Value := fileB
            ctl["password"].Value := ""
            ctl["encryptNames"].Value := 0
            ctl["overwrite"].Value := 0
            ctl["level"].Value := 1
            ctl["jpeg"].Value := 1
            ctl["solid"].Value := 1
            CramGuiApp.CheckArgs(results, "创建：基本 ZIP", app.BuildCommand("create"),
                ["a", newArchive, "--auto", "--", app.AbsolutePath(fileB)])

            ctl["archive"].Value := existingArchive
            CramGuiApp.CheckBuildFails(app, results, "创建：已有目标且未勾选覆写", "create")
            ctl["archive"].Value := testRoot "\new hidden.7z"
            ctl["encryptNames"].Value := 1
            CramGuiApp.CheckBuildFails(app, results, "创建：隐藏文件名但无密码", "create")
            ctl["password"].Value := "p"
            ctl["encryptNames"].Value := 1
            ctl["inputs"].Value := testRoot "\missing-input.txt"
            CramGuiApp.CheckBuildFails(app, results, "创建：输入路径不存在", "create")
            ctl["inputs"].Value := fileB
            ctl["archive"].Value := testRoot "\bad extension.rar"
            ctl["password"].Value := ""
            ctl["encryptNames"].Value := 0
            CramGuiApp.CheckBuildFails(app, results, "创建：不可写格式", "create")

            ; ---- extract
            app.SelectPage("extract")
            ctl := app.pages["extract"].ctl
            ctl["archive"].Value := srcZip
            ctl["dest"].Value := extractDir
            ctl["password"].Value := "zip secret"
            ctl["skip"].Value := 1
            CramGuiApp.CheckArgs(results, "解压：目标、密码与 skip", app.BuildCommand("extract"),
                ["x", app.AbsolutePath(srcZip), "-o", extractDir, "-p", "zip secret", "--skip"])
            ctl["dest"].Value := ""
            ctl["password"].Value := ""
            ctl["skip"].Value := 0
            CramGuiApp.CheckArgs(results, "解压：全部默认", app.BuildCommand("extract"),
                ["x", app.AbsolutePath(srcZip)])
            ctl["archive"].Value := testRoot "\missing.zip"
            CramGuiApp.CheckBuildFails(app, results, "解压：归档不存在", "extract")

            ; ---- list / test
            app.SelectPage("list")
            ctl := app.pages["list"].ctl
            ctl["archive"].Value := srcZip
            ctl["password"].Value := "list pw"
            CramGuiApp.CheckArgs(results, "列表：带密码", app.BuildCommand("list"),
                ["l", app.AbsolutePath(srcZip), "-p", "list pw"])
            app.SelectPage("test")
            ctl := app.pages["test"].ctl
            ctl["archive"].Value := srcCram
            ctl["password"].Value := ""
            CramGuiApp.CheckArgs(results, "完整性校验：无密码", app.BuildCommand("test"),
                ["t", app.AbsolutePath(srcCram)])

            ; ---- convert
            app.SelectPage("convert")
            ctl := app.pages["convert"].ctl
            ctl["source"].Value := srcCram
            ctl["dest"].Value := dest7z
            ctl["sourcePassword"].Value := "source secret"
            ctl["destPassword"].Value := "dest secret"
            ctl["level"].Value := 5
            ctl["jpeg"].Value := 3
            ctl["solid"].Value := 2
            ctl["encryptNames"].Value := 1
            ctl["overwrite"].Value := 1
            CramGuiApp.CheckArgs(results, "转换：全部常用选项", app.BuildCommand("convert"),
                ["conv", app.AbsolutePath(srcCram), dest7z, "-p", "source secret", "--encrypt", "dest secret",
                 "--store", "--no-recompress", "--solid", "--encrypt-names", "--overwrite"])
            ctl["source"].Value := srcZip
            ctl["dest"].Value := newConvert
            ctl["sourcePassword"].Value := ""
            ctl["destPassword"].Value := ""
            ctl["level"].Value := 1
            ctl["jpeg"].Value := 1
            ctl["solid"].Value := 1
            ctl["encryptNames"].Value := 0
            ctl["overwrite"].Value := 0
            CramGuiApp.CheckArgs(results, "转换：全部默认", app.BuildCommand("convert"),
                ["conv", app.AbsolutePath(srcZip), newConvert, "--auto"])
            ctl["dest"].Value := srcZip
            CramGuiApp.CheckBuildFails(app, results, "转换：源与目标相同", "convert")

            ; ---- download
            app.SelectPage("download")
            ctl := app.pages["download"].ctl
            source1 := "https://example.test/download/file%20one.bin"
            ctl["sources"].Value := source1
            ctl["out"].Value := testRoot "\downloaded file.bin"
            ctl["extract"].Value := extractDir
            ctl["connections"].Value := "16"
            ctl["chunk"].Value := "8"
            sha := "0123456789ABCDEF0123456789abcdef0123456789abcdef0123456789ABCDEF"
            ctl["sha256"].Value := sha
            ctl["auto"].Value := 1
            ctl["discover"].Value := 1
            ctl["password"].Value := "archive pass"
            CramGuiApp.CheckArgs(results, "下载：镜像发现、自动连接、校验、解压", app.BuildCommand("download"),
                ["dl", source1, "-o", testRoot "\downloaded file.bin", "--extract", extractDir,
                 "-n", "16", "--chunk", "8", "--sha256", StrLower(sha), "--discover", "--auto", "-p", "archive pass"])
            ctl["sources"].Value := "https://mirror1.test/file.bin`nhttps://mirror2.test/file.bin"
            ctl["discover"].Value := 0
            ctl["auto"].Value := 0
            ctl["out"].Value := ""
            ctl["extract"].Value := ""
            ctl["connections"].Value := ""
            ctl["chunk"].Value := ""
            ctl["sha256"].Value := ""
            ctl["password"].Value := ""
            CramGuiApp.CheckArgs(results, "下载：两个镜像、默认值", app.BuildCommand("download"),
                ["dl", "https://mirror1.test/file.bin", "https://mirror2.test/file.bin"])
            ctl["sources"].Value := source1 "`n" source1
            ctl["discover"].Value := 1
            CramGuiApp.CheckBuildFails(app, results, "下载：--discover 用于多个来源", "download")
            ctl["discover"].Value := 0
            ctl["sha256"].Value := "abc"
            CramGuiApp.CheckBuildFails(app, results, "下载：SHA-256 长度错误", "download")
            ctl["sha256"].Value := ""
            ctl["connections"].Value := "0"
            CramGuiApp.CheckBuildFails(app, results, "下载：连接数为 0", "download")

            ; ---- mount
            app.SelectPage("mount")
            ctl := app.pages["mount"].ctl
            ctl["mode"].Value := 1
            ctl["archive"].Value := srcCram
            ctl["dir"].Value := testRoot "\mount point"
            ctl["password"].Value := "mount secret"
            ctl["writable"].Value := 1
            ctl["remember"].Value := 1
            CramGuiApp.CheckArgs(results, "挂载：writable + remember + 密码", app.BuildCommand("mount"),
                ["mount", "--writable", "--remember", "-p", "mount secret", app.AbsolutePath(srcCram), testRoot "\mount point"])
            ctl["mode"].Value := 2
            ctl["password"].Value := ""
            ctl["writable"].Value := 0
            ctl["remember"].Value := 0
            CramGuiApp.CheckArgs(results, "挂载：自检", app.BuildCommand("mount"),
                ["mount", "--selftest", app.AbsolutePath(srcCram), testRoot "\mount point"])
            ctl["mode"].Value := 3
            CramGuiApp.CheckArgs(results, "挂载：恢复记录", app.BuildCommand("mount"), ["mount", "--restore"])
            ctl["mode"].Value := 4
            CramGuiApp.CheckArgs(results, "挂载：列出记录", app.BuildCommand("mount"), ["mount", "--list"])
            ctl["mode"].Value := 5
            ctl["dir"].Value := testRoot "\mount to forget"
            CramGuiApp.CheckArgs(results, "挂载：忘记记录", app.BuildCommand("mount"),
                ["mount", "--forget", testRoot "\mount to forget"])

            ; ---- dedup
            app.SelectPage("dedup")
            ctl := app.pages["dedup"].ctl
            ctl["sources"].Value := dirIn . "`n" . fileA
            ctl["minSize"].Value := "100"
            ctl["similar"].Value := 1
            ctl["distance"].Value := 6
            ctl["json"].Value := 0
            ctl["link"].Value := 1
            ctl["quarantine"].Value := 1
            ctl["quarantineDir"].Value := qdir
            ctl["keep"].Value := 2
            ctl["apply"].Value := 1
            CramGuiApp.CheckArgs(results, "去重：完全查重 + 回收预览/执行", app.BuildCommand("dedup"),
                ["dedup", app.AbsolutePath(dirIn), app.AbsolutePath(fileA), "--min-size", "100", "--similar", "--similar-distance", "5",
                 "--link", "--quarantine", qdir, "--apply", "--keep", "oldest"])
            ctl["sources"].Value := dirIn
            ctl["minSize"].Value := ""
            ctl["similar"].Value := 0
            ctl["json"].Value := 0
            ctl["link"].Value := 0
            ctl["quarantine"].Value := 0
            ctl["apply"].Value := 0
            ctl["keep"].Value := 1
            CramGuiApp.CheckArgs(results, "去重：默认只报告", app.BuildCommand("dedup"),
                ["dedup", app.AbsolutePath(dirIn)])
            ctl["json"].Value := 1
            ctl["similar"].Value := 1
            ctl["minSize"].Value := "1"
            ctl["distance"].Value := 9
            CramGuiApp.CheckArgs(results, "去重：JSON 扫描", app.BuildCommand("dedup"),
                ["dedup", app.AbsolutePath(dirIn), "--min-size", "1", "--similar", "--similar-distance", "8", "--json"])
            ctl["json"].Value := 0
            ctl["apply"].Value := 1
            CramGuiApp.CheckBuildFails(app, results, "去重：执行回收但没有回收方式", "dedup")
            ctl["json"].Value := 1
            ctl["link"].Value := 1
            CramGuiApp.CheckBuildFails(app, results, "去重：JSON 与回收参数冲突", "dedup")
            ctl["json"].Value := 0
            ctl["link"].Value := 0
            ctl["apply"].Value := 0
            ctl["sources"].Value := testRoot "\does not exist"
            CramGuiApp.CheckBuildFails(app, results, "去重：扫描路径不存在", "dedup")

            ; ---- recovery
            app.SelectPage("recovery")
            ctl := app.pages["recovery"].ctl
            ctl["mode"].Value := 1
            ctl["file"].Value := recoveryFile
            ctl["redundancy"].Value := "12.5"
            ctl["inPlace"].Value := 0
            ctl["out"].Value := ""
            CramGuiApp.CheckArgs(results, "冗余：创建 12.5%", app.BuildCommand("recovery"),
                ["rec", "create", app.AbsolutePath(recoveryFile), "-r", "12.5"])
            ctl["redundancy"].Value := ""
            CramGuiApp.CheckArgs(results, "冗余：创建使用默认比例", app.BuildCommand("recovery"),
                ["rec", "create", app.AbsolutePath(recoveryFile)])
            ctl["mode"].Value := 2
            CramGuiApp.CheckArgs(results, "冗余：校验", app.BuildCommand("recovery"),
                ["rec", "verify", app.AbsolutePath(recoveryFile)])
            ctl["mode"].Value := 3
            ctl["out"].Value := testRoot "\recovered copy.bin"
            ctl["inPlace"].Value := 0
            CramGuiApp.CheckArgs(results, "冗余：修复到新文件", app.BuildCommand("recovery"),
                ["rec", "repair", app.AbsolutePath(recoveryFile), "-o", testRoot "\recovered copy.bin"])
            ctl["inPlace"].Value := 1
            CramGuiApp.CheckArgs(results, "冗余：原地修复", app.BuildCommand("recovery"),
                ["rec", "repair", app.AbsolutePath(recoveryFile), "--in-place"])
            ctl["mode"].Value := 1
            ctl["redundancy"].Value := "0"
            CramGuiApp.CheckBuildFails(app, results, "冗余：比例小于 1", "recovery")
            ctl["redundancy"].Value := "101"
            CramGuiApp.CheckBuildFails(app, results, "冗余：比例大于 100", "recovery")

            ; ---- sign / verify / keygen
            app.SelectPage("sign")
            ctl := app.pages["sign"].ctl
            ctl["file"].Value := signingFile
            ctl["keyfile"].Value := keyFile
            CramGuiApp.CheckArgs(results, "签名：私钥", app.BuildCommand("sign"),
                ["sign", app.AbsolutePath(signingFile), "-k", app.AbsolutePath(keyFile)])
            app.SelectPage("verify")
            ctl := app.pages["verify"].ctl
            ctl["file"].Value := signingFile
            pub := "0123456789abcdef0123456789ABCDEF0123456789abcdef0123456789ABCDEF"
            ctl["pubkey"].Value := pub
            CramGuiApp.CheckArgs(results, "验签：固定公钥", app.BuildCommand("verify"),
                ["verify", app.AbsolutePath(signingFile), "--key", StrLower(pub)])
            ctl["pubkey"].Value := ""
            CramGuiApp.CheckArgs(results, "验签：不固定公钥", app.BuildCommand("verify"),
                ["verify", app.AbsolutePath(signingFile)])
            ctl["pubkey"].Value := "1234"
            CramGuiApp.CheckBuildFails(app, results, "验签：公钥格式错误", "verify")
            app.SelectPage("keygen")
            ctl := app.pages["keygen"].ctl
            newKey := testRoot "\new-key.key"
            ctl["keyfile"].Value := newKey
            CramGuiApp.CheckArgs(results, "密钥：生成新密钥", app.BuildCommand("keygen"),
                ["keygen", newKey])
            ctl["keyfile"].Value := existingKey
            CramGuiApp.CheckBuildFails(app, results, "密钥：拒绝覆盖已有文件", "keygen")

            ; ---- sfx / shell / update / diag / about
            app.SelectPage("sfx")
            ctl := app.pages["sfx"].ctl
            ctl["payload"].Value := srcCram
            ctl["out"].Value := outExe
            ctl["overwrite"].Value := 0
            CramGuiApp.CheckArgs(results, "自解压：基本命令", app.BuildCommand("sfx"),
                ["make-sfx", app.AbsolutePath(srcCram), outExe])
            ctl["out"].Value := existingExe
            ctl["overwrite"].Value := 1
            CramGuiApp.CheckArgs(results, "自解压：覆写", app.BuildCommand("sfx"),
                ["make-sfx", app.AbsolutePath(srcCram), existingExe, "--overwrite"])
            ctl["payload"].Value := srcZip
            CramGuiApp.CheckBuildFails(app, results, "自解压：输入不是 cram", "sfx")

            app.SelectPage("shell")
            ctl := app.pages["shell"].ctl
            for i, expectedAction in ["status", "install", "uninstall"] {
                ctl["action"].Value := i
                CramGuiApp.CheckArgs(results, "右键菜单：" expectedAction, app.BuildCommand("shell"), ["shell", expectedAction])
            }

            app.SelectPage("update")
            ctl := app.pages["update"].ctl
            ctl["mode"].Value := 1
            CramGuiApp.CheckArgs(results, "更新：仅检查", app.BuildCommand("update"), ["update", "--check"])
            ctl["mode"].Value := 2
            CramGuiApp.CheckArgs(results, "更新：安装最新", app.BuildCommand("update"), ["update"])
            ctl["mode"].Value := 3
            CramGuiApp.CheckArgs(results, "更新：强制重装", app.BuildCommand("update"), ["update", "--force"])

            app.SelectPage("diag")
            ctl := app.pages["diag"].ctl
            for i, expectedAction in ["status", "on", "off", "report", "where"] {
                ctl["action"].Value := i
                ctl["fullPaths"].Value := 0
                CramGuiApp.CheckArgs(results, "诊断：" expectedAction, app.BuildCommand("diag"), ["diag", expectedAction])
            }
            ctl["action"].Value := 4
            ctl["fullPaths"].Value := 1
            CramGuiApp.CheckArgs(results, "诊断：报告含完整路径", app.BuildCommand("diag"),
                ["diag", "report", "--full-paths"])

            app.SelectPage("about")
            CramGuiApp.CheckArgs(results, "关于：版本命令", app.BuildCommand("about"), ["--version"])

            ; ---- global flags, masking, argv quoting
            app.diagChk.Value := 0
            app.fullChk.Value := 0
            app.SelectPage("create")
            baseArgs := ["a", newArchive, "--auto", "--", fileB]
            CramGuiApp.CheckArgs(results, "全局：未勾选时不留额外参数", app.ApplyGlobalArgs(baseArgs, "create"), baseArgs)
            app.diagChk.Value := 1
            app.fullChk.Value := 1
            app.UpdateGlobalOptionUi()
            CramGuiApp.CheckArgs(results, "全局：--diag-report + --full-paths",
                app.ApplyGlobalArgs(baseArgs, "create"), ["a", newArchive, "--auto", "--", fileB, "--diag-report", "--full-paths"])
            CramGuiApp.CheckValue(results, "全局：勾选诊断时路径选项可用", app.fullChk.Enabled, 1)
            app.SelectPage("mount")
            CramGuiApp.CheckValue(results, "全局：挂载页禁用运行诊断", app.diagChk.Enabled, 0)
            CramGuiApp.CheckValue(results, "全局：切到不支持页面后清空诊断选项", app.diagChk.Value, 0)
            CramGuiApp.CheckArgs(results, "全局：挂载命令不附加诊断", app.ApplyGlobalArgs(["mount", "--restore"], "mount"), ["mount", "--restore"])
            app.SelectPage("create")
            app.diagChk.Value := 1
            app.fullChk.Value := 1
            app.UpdateGlobalOptionUi()
            app.SelectPage("about")
            CramGuiApp.CheckValue(results, "全局：关于页禁用诊断", app.diagChk.Enabled, 0)
            CramGuiApp.CheckArgs(results, "全局：关于页不带诊断", app.ApplyGlobalArgs(["--version"], "about"), ["--version"])
            app.diagChk.Value := 0
            app.fullChk.Value := 0
            app.UpdateGlobalOptionUi()

            rawArgs := ["a", "archive", "-p", "top secret", "--encrypt", "another secret"]
            masked := app.MaskArgs(rawArgs)
            CramGuiApp.CheckArgs(results, "日志掩码：-p 与 --encrypt",
                masked, ["a", "archive", "-p", "•••", "--encrypt", "•••"])
            CramGuiApp.CheckValue(results, "掩码不修改原始参数", rawArgs[4], "top secret")

            CramGuiApp.CheckValue(results, "argv：普通参数", app.QuoteArg("plain"), '"plain"')
            CramGuiApp.CheckValue(results, "argv：空参数", app.QuoteArg(""), '""')
            CramGuiApp.CheckValue(results, "argv：空格", app.QuoteArg("a b"), '"a b"')
            CramGuiApp.CheckValue(results, "argv：尾随反斜杠", app.QuoteArg("C:\Program Files\"), '"C:\Program Files\\"')
            CramGuiApp.CheckValue(results, "argv：内嵌双引号", app.QuoteArg('a"b'), '"a\"b"')

            ; ---- browse-button regression: Click supplies two event arguments after the handler's bound data.
            browseEdit := app.pages["extract"].ctl["dest"]
            browseResult := testRoot "\browse result 中文 空格.txt"
            browseHandler := app.CreateBrowseHandler(browseEdit, "open", (*) => browseResult)
            browseError := ""
            try browseHandler.Call("dummy GuiControl", "dummy Info")
            catch Error as e
                browseError := e.Message
            CramGuiApp.CheckValue(results, "浏览：按钮回调可接受事件参数（回归）", browseError, "")
            CramGuiApp.CheckValue(results, "浏览：按钮回调将所选路径写回输入框", browseEdit.Value, browseResult)

            ; ---- dynamic UI states
            app.SelectPage("mount")
            ctl := app.pages["mount"].ctl
            ctl["mode"].Value := 5
            app.UpdateMountUi()
            CramGuiApp.CheckValue(results, "挂载界面：忘记模式禁用归档框", ctl["archive"].Enabled, 0)
            CramGuiApp.CheckValue(results, "挂载界面：忘记模式启用目录框", ctl["dir"].Enabled, 1)
            ctl["mode"].Value := 1
            app.UpdateMountUi()
            CramGuiApp.CheckValue(results, "挂载界面：挂载模式启用归档框", ctl["archive"].Enabled, 1)

            app.SelectPage("dedup")
            ctl := app.pages["dedup"].ctl
            ctl["json"].Value := 1
            ctl["link"].Value := 1
            ctl["quarantine"].Value := 1
            ctl["apply"].Value := 1
            ctl["similar"].Value := 1
            app.OnDedupJsonChange()
            CramGuiApp.CheckValue(results, "去重界面：JSON 清空回收选项", ctl["link"].Value + ctl["quarantine"].Value + ctl["apply"].Value, 0)
            CramGuiApp.CheckValue(results, "去重界面：JSON 禁用回收选项", ctl["link"].Enabled, 0)
            CramGuiApp.CheckValue(results, "去重界面：相似图片启用距离", ctl["distance"].Enabled, 1)
            ctl["json"].Value := 0
            app.UpdateDedupUi()

            app.SelectPage("recovery")
            ctl := app.pages["recovery"].ctl
            ctl["mode"].Value := 3
            ctl["inPlace"].Value := 1
            app.UpdateRecoveryUi()
            CramGuiApp.CheckValue(results, "恢复界面：原地修复禁用输出框", ctl["out"].Enabled, 0)
            ctl["mode"].Value := 1
            ctl["inPlace"].Value := 0
            app.UpdateRecoveryUi()
            CramGuiApp.CheckValue(results, "恢复界面：创建模式启用比例", ctl["redundancy"].Enabled, 1)
            CramGuiApp.CheckValue(results, "恢复界面：创建模式禁用原地修复", ctl["inPlace"].Enabled, 0)

            app.SelectPage("diag")
            ctl := app.pages["diag"].ctl
            ctl["action"].Value := 1
            app.UpdateDiagUi()
            CramGuiApp.CheckValue(results, "诊断界面：非报告模式禁用完整路径", ctl["fullPaths"].Enabled, 0)
            ctl["action"].Value := 4
            app.UpdateDiagUi()
            CramGuiApp.CheckValue(results, "诊断界面：报告模式启用完整路径", ctl["fullPaths"].Enabled, 1)

            ; Preview must never reveal a password.
            app.SelectPage("create")
            ctl := app.pages["create"].ctl
            ctl["archive"].Value := newArchive
            ctl["inputs"].Value := fileB
            ctl["password"].Value := "never-show-this"
            ctl["encryptNames"].Value := 0
            ctl["overwrite"].Value := 0
            ctl["level"].Value := 1
            ctl["jpeg"].Value := 1
            ctl["solid"].Value := 1
            app.RefreshPreview()
            CramGuiApp.CheckValue(results, "预览：密码不出现在界面", InStr(app.previewEdit.Value, "never-show-this") = 0 ? 1 : 0, 1)
            CramGuiApp.CheckValue(results, "预览：密码显示为圆点", InStr(app.previewEdit.Value, "•••") > 0 ? 1 : 0, 1)

            ; Each page must have registered controls and a complete title.
            for id in app.pageIds {
                CramGuiApp.CheckValue(results, "页面元数据完整：" id,
                    (app.pages[id].controls.Length > 0 && app.pages[id].title != "" && app.pages[id].desc != "") ? 1 : 0, 1)
            }

            ; ---- backend directory selection and local UTF-8 configuration
            SplitPath(app.cramExe, , &origRuntimeDir)
            backendDir := testRoot "\后端 程序 目录"
            emptyBackendDir := testRoot "\空目录"
            DirCreate(backendDir)
            DirCreate(emptyBackendDir)
            for binName in ["cram.exe", "cram-extract.exe", "cram_shell.dll", "libwinpthread-1.dll"]
                FileCopy(app.JoinPath(origRuntimeDir, binName), app.JoinPath(backendDir, binName), 1)
            backendExe := app.AbsolutePath(app.JoinPath(backendDir, "cram.exe"))
            CramGuiApp.CheckValue(results, "配置：正式配置为程序旁的 CramGUI.ini",
                CramGuiApp.DefaultSettingsPath(), A_ScriptDir "\CramGUI.ini")
            CramGuiApp.CheckValue(results, "配置：自检使用独立临时配置文件",
                InStr(app.settingsPath, "CramGUI-selftest-") > 0 ? 1 : 0, 1)
            CramGuiApp.CheckValue(results, "后端目录：带中文和空格的测试后端副本存在",
                FileExist(backendExe) ? 1 : 0, 1)

            app.SelectPage("about")
            ctl := app.pages["about"].ctl
            originalExe := app.cramExe
            ctl["cramDir"].Value := emptyBackendDir
            CramGuiApp.CheckValue(results, "后端目录：缺少 cram.exe 的目录被拒绝",
                app.ApplyBackendDirectory(false) ? 0 : 1, 1)
            CramGuiApp.CheckValue(results, "后端目录：应用失败后保留旧后端", app.cramExe, originalExe)
            ctl["cramDir"].Value := Chr(34) . backendDir . Chr(34)
            CramGuiApp.CheckValue(results, "后端目录：带中文、空格和引号的输入可应用",
                app.ApplyBackendDirectory(false) ? 1 : 0, 1)
            CramGuiApp.CheckValue(results, "后端目录：选用目录中的 cram.exe", app.cramExe, backendExe)
            CramGuiApp.CheckValue(results, "后端目录：目录框回显为不带引号的路径",
                ctl["cramDir"].Value, app.AbsolutePath(backendDir))
            CramGuiApp.CheckValue(results, "后端目录：本地配置文件已建立", FileExist(app.settingsPath) ? 1 : 0, 1)
            CramGuiApp.CheckValue(results, "后端目录：从 UTF-8 配置读回中文和空格",
                app.ReadBackendDirFromConfig(), app.AbsolutePath(backendDir))
            CramGuiApp.CheckValue(results, "后端目录：重新读取配置得到所选 cram.exe", app.ResolveCram(), backendExe)
            CramGuiApp.CheckValue(results, "后端目录：新目录组件检查正常",
                InStr(app.aboutComponentsLabel.Text, "已找到") > 0 ? 1 : 0, 1)

            ; Real process smoke test: CreateProcessW + pipe + UTF-8 capture.
            app.diagChk.Value := 0
            app.fullChk.Value := 0
            app.SelectPage("about")
            app.StartJob(["--version"])
            deadline := A_TickCount + 8000
            while (app.job.running && A_TickCount < deadline) {
                app.PollJob()
                Sleep 20
            }
            CramGuiApp.CheckValue(results, "实际进程：--version 在超时前结束", app.job.running ? 0 : 1, 1)
            if app.job.running
                app.StopCurrent()
            CramGuiApp.CheckValue(results, "实际进程：退出码为 0", app.job.exitCode, 0)
            CramGuiApp.CheckValue(results, "实际进程：捕获到版本输出", InStr(app.logText, "cram 2.0.2") > 0 ? 1 : 0, 1)
            CramGuiApp.CheckValue(results, "实际进程：状态显示完成", InStr(app.statusLabel.Text, "完成") > 0 ? 1 : 0, 1)
            CramGuiApp.CheckValue(results, "实际进程：从含中文和空格的目录成功启动",
                InStr(app.logText, backendExe) > 0 ? 1 : 0, 1)

            ; Real round trip through the same RunCurrent path as the buttons:
            ; Unicode paths, spaces, an encoded ZIP password containing quotes and a backslash.
            e2eArchive := testRoot "\界面 往返.zip"
            e2eDest := testRoot "\界面 还原"
            e2ePw := "e2e-Pass & " . Chr(34) . "中" . Chr(34) . " " . Chr(92) . " tail"
            app.diagChk.Value := 0
            app.fullChk.Value := 0
            app.SelectPage("create")
            ctl := app.pages["create"].ctl
            ctl["archive"].Value := e2eArchive
            ctl["inputs"].Value := Chr(34) . fileA . Chr(34) . "`n" . dirIn
            ctl["password"].Value := e2ePw
            ctl["encryptNames"].Value := 0
            ctl["overwrite"].Value := 0
            ctl["level"].Value := 2
            ctl["jpeg"].Value := 1
            ctl["solid"].Value := 1
            app.RunCurrent()
            createDone := CramGuiApp.WaitForJob(app, 20000)
            CramGuiApp.CheckValue(results, "实际往返：创建在超时前结束", createDone ? 1 : 0, 1)
            if !createDone
                app.StopCurrent()
            CramGuiApp.CheckValue(results, "实际往返：创建退出码为 0", createDone ? app.job.exitCode : -1, 0)
            CramGuiApp.CheckValue(results, "实际往返：归档文件已生成", FileExist(e2eArchive) ? 1 : 0, 1)
            CramGuiApp.CheckValue(results, "实际往返：密码未进入日志", InStr(app.logText, e2ePw) > 0 ? 0 : 1, 1)

            app.SelectPage("list")
            ctl := app.pages["list"].ctl
            ctl["archive"].Value := e2eArchive
            ctl["password"].Value := e2ePw
            app.RunCurrent()
            listDone := CramGuiApp.WaitForJob(app, 20000)
            CramGuiApp.CheckValue(results, "实际往返：列表在超时前结束", listDone ? 1 : 0, 1)
            if !listDone
                app.StopCurrent()
            CramGuiApp.CheckValue(results, "实际往返：列表退出码为 0", listDone ? app.job.exitCode : -1, 0)
            CramGuiApp.CheckValue(results, "实际往返：列表输出包含成员名", InStr(app.logText, "a file.txt") > 0 ? 1 : 0, 1)

            app.SelectPage("extract")
            ctl := app.pages["extract"].ctl
            ctl["archive"].Value := e2eArchive
            ctl["dest"].Value := e2eDest
            ctl["password"].Value := e2ePw
            ctl["skip"].Value := 0
            app.RunCurrent()
            extractDone := CramGuiApp.WaitForJob(app, 20000)
            CramGuiApp.CheckValue(results, "实际往返：解压在超时前结束", extractDone ? 1 : 0, 1)
            if !extractDone
                app.StopCurrent()
            CramGuiApp.CheckValue(results, "实际往返：解压退出码为 0", extractDone ? app.job.exitCode : -1, 0)
            CramGuiApp.CheckValue(results, "实际往返：文件已还原", FileExist(e2eDest "\a file.txt") ? 1 : 0, 1)
        } catch Error as e {
            results.Push({name: "自检执行过程中出现意外错误", ok: false, detail: e.Message " @ " e.File ":" e.Line})
        }

        passed := 0
        failed := 0
        report := ""
        for r in results {
            if r.ok
                passed += 1
            else
                failed += 1
            report .= (r.ok ? "[PASS] " : "[FAIL] ") r.name "`r`n"
            if (r.HasProp("detail") && r.detail != "")
                report .= "       " StrReplace(r.detail, "`n", "`r`n       ") "`r`n"
        }
        report := "Cram 桌面控制台 " APP_VERSION " 自检`r`n"
            . "cram " TARGET_CRAM_VERSION " · AutoHotkey " A_AhkVersion "`r`n"
            . "结果：" passed " 通过，" failed " 失败，合计 " (passed + failed) " 项`r`n`r`n" report
        if IsSet(testRoot) {
            if (DirExist(testRoot) && !InStr(outPath, testRoot)) {
                try DirDelete(testRoot, true)
            }
        }
        SplitPath(outPath, , &outDir)
        if (outDir != "")
            DirCreate(outDir)
        try FileDelete(outPath)
        FileAppend(report, outPath, "UTF-8")
        if IsObject(app) {
            if (InStr(app.settingsPath, "CramGUI-selftest-") > 0 && FileExist(app.settingsPath))
                try FileDelete(app.settingsPath)
            try app.gui.Destroy()
        }
        ExitApp(failed ? 1 : 0)
    }

    static TouchFile(path) {
        f := FileOpen(path, "w")
        f.Close()
    }

    static WaitForJob(app, timeoutMs := 15000) {
        deadline := A_TickCount + timeoutMs
        while (app.job.running && A_TickCount < deadline) {
            app.PollJob()
            Sleep 20
        }
        return !app.job.running
    }

    static ArraysEqual(actual, expected) {
        try {
            if (actual.Length != expected.Length)
                return false
            Loop actual.Length {
                if (String(actual[A_Index]) !== String(expected[A_Index]))
                    return false
            }
            return true
        } catch {
            return false
        }
    }

    static ArrayText(arr) {
        try {
            text := "["
            for v in arr {
                if (A_Index > 1)
                    text .= ", "
                text .= '"' v '"'
            }
            return text "]"
        } catch {
            return "<not an array>"
        }
    }

    static CheckArgs(results, name, actual, expected) {
        ok := CramGuiApp.ArraysEqual(actual, expected)
        detail := ""
        if !ok
            detail := "expected: " . CramGuiApp.ArrayText(expected) . "`nactual:   " . CramGuiApp.ArrayText(actual)
        results.Push({name: name, ok: ok, detail: detail})
    }

    static CheckValue(results, name, actual, expected) {
        ok := (String(actual) == String(expected))
        detail := ""
        if !ok
            detail := "expected: " . String(expected) . " | actual: " . String(actual)
        results.Push({name: name, ok: ok, detail: detail})
    }

    static CheckBuildFails(app, results, name, pageId) {
        try {
            app.BuildCommand(pageId)
            results.Push({name: name, ok: false, detail: "预期校验失败，但命令构建成功。"})
        } catch ValueError as e {
            results.Push({name: name, ok: true, detail: ""})
        } catch Error as e {
            results.Push({name: name, ok: false, detail: "出现非预期错误：" e.Message " @ " e.File ":" e.Line})
        }
    }
}
