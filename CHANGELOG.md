# Changelog

All notable changes to this project will be documented in this file.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [0.23.30-alpha]

> 背景：这是 2026-12-25 全量代码审查留下的最后一条重点问题（前两条分别在 0.23.27 与 0.23.28 / 0.23.29 处理）：充电侧的温度暂停在 macOS 27 上没有接到执行通道。本批把它接上，并如实补全各处说明。新路径已通过自动化场景与变异实证，但还没有在真机上经历一次真实的过热事件——验证办法见文末「未尽事项」。

### Fixed

- **macOS 27 上电池过热时暂停充电，此前不生效，现在生效**：温度暂停的规则不变——电池到达暂停阈值（默认 40 °C）时暂停充电，降到恢复点（暂停阈值减滞回，默认 37 °C）以下后恢复，阈值在通用页可调。此前这条规则只在 macOS 26 及更早系统上执行：这些系统靠一组充电控制键停充，27 上这组键已经不存在，守护进程在 27 上执行限充走的是另一条通道（限充域），那条通道里没有温度输入——于是电池低于上限、正在充电时即使过热也会继续充，「充满一次」与校准的充电阶段会一直充到 100，放电因过热终止后也会在降温前重新开始充电。现在 27 上由守护进程经限充域通道执行同一规则：
  - 进入条件三条同时满足：电池温度到达暂停阈值、正在外接供电、电量低于当前上限。进入时把充电上限临时降到当前电量（例如 62 %），系统随之停止充电。
  - 保持期间上限只降不升：系统充电代理跟随上限值需要几分钟，期间电量可能再涨 1–2 %，上限会跟着下移到当前电量。如果这时你把限充上限调到更低，以你的设置为准。
  - 电池降到恢复点以下后，上限恢复为原值。
  - 覆盖常规限充、「充满一次」窗口内、校准的充电阶段、放电与校准放电因过热终止后的重新充电，以及限充域通道降级期间。
- **放电因过热终止后先不回充**：27 上此前放电因过热终止后会立即重新充电（上一条的一部分）；现在电量保持在终止时的位置，等电池降到恢复点以下再充——与 26 及更早系统一致。
- **面板与医生如实显示**：27 上热暂停期间面板温度段显示「暂停中」，`cellar doctor` 的「热暂停配置」项附注「当前热暂停在位」。
- **与 26 及更早系统的两点差异**（27 的通道固有）：① 不是即时生效——系统充电代理跟随上限值通常需要几分钟，期间电量可能再涨 1–2 %；② 系统自己发起的维护充满 / 校准期间，Cellar 不与系统对抗——这是既有的让位做法（维护充满见 0.23.25 的说明，校准识别见 0.21.0），这段时间热暂停不生效。

### Changed

- **App 的定时对账在热暂停期间不再写系统充电上限**：App 有一项每 30 秒一次的对账，在「充满一次」窗口、限充域通道降级等状态下，发现系统充电上限与期望不符就写回。热暂停是把上限有意压低，这项对账会在 30 秒内把它写回去、顶掉热暂停；现在热暂停在位时这项对账暂停。本条需要 App 与守护进程一起升级才完整（见下）。
- **`cellar doctor` 的「热暂停配置」项在 macOS 27 上追加执行方式说明**（经限充域通道执行；过热时把上限降到当前电量，冷却后恢复；生效有分钟级延迟）。26 及更早系统上这一项的文字不变；守护进程版本低于 0.23.30 时也不附注（旧守护进程没有这项行为）。
- **守护进程日志（daemon.log）新增两类记录**：每次热暂停有「热钳进入（27）：」「热钳退出（27）：」两行，写明当时的电池温度、暂停 / 恢复阈值与上限变化；限充域每拍记录的行尾新增 `thermal=` 字段（热暂停期间的钳制值——进入时的电量、只降不升；不在暂停时为 `-`）。
- **27 上睡眠时的一行日志由错误级改为信息级**：daemon.log 里的「睡眠策略未执行：无控制后端」在 27 上属预期（27 上没有可执行的睡前停充），现在记为信息级并注明「27 平台终态」；26 及更早系统上同一行仍记错误级——那里出现表示控制后端异常丢失。
- **文档同步**：README（中 / 英）、FAQ、SECURITY.md 里温度暂停的说明补充了 macOS 27 的执行方式与上述两点差异。
- **测试工具新增 57 个场景**（1115 → 1172，断言 2955 → 3135）：热暂停的进入 / 保持 / 退出与边界、暂停是否实际生效的判据（限充本身停充时不标「暂停中」；限充通道降级期间的静默判据单独覆盖）、限充域状态机在热暂停期间的配合、与 App 对账的静默门、守护进程源码接线与 App 调用点的钉死检查、`cellar doctor` 附注的版本门。

### 安装与升级

- **本批 App 与守护进程都有变更：先升级 App，再重装守护进程**。守护进程由 App 安装，所以顺序是先让 App 升到本版。重装之前，正在运行的旧守护进程继续按旧行为工作，限充管理不受影响，只是 27 上的热暂停要等新守护进程装好才生效。旧守护进程一旦重启（例如重启电脑），会因签名钉扎失配被系统拒绝启动——届时守护进程节出现黄色提示行（App 升级后签名失配形态），点「重新注册守护进程」一键修复即可（0.23.22 既有功能）。想提前处理：在守护进程节先「卸载守护进程」再「安装守护进程」，或在终端重跑安装命令。
- dmg 拖拽 / zip 解压覆盖 / Sparkle 应用内自动更新均可。

### 未尽事项

- **27 上的热暂停还没有在真机上经历过真实过热事件**（电池到 40 °C 无法按需复现）。逻辑经自动化场景与逐项变异实证；系统充电代理对压低上限的跟随速度、以及与系统维护充满 / 校准交错时的表现，仍待真机确认。想主动验证：通用页把热暂停阈值临时调到 35.0 °C、滞回 1.0 °C（需限充开启、外接供电、电量低于上限），电池到 35 °C 时 daemon.log 应出现「热钳进入（27）：」、面板温度段显示「暂停中」，上限降到当时的电量并停在那里；电池降到 34 °C 以下出现「热钳退出（27）：」，上限恢复。验证完把阈值调回 40 °C / 3 °C。

## [0.23.29-alpha]

> 背景：0.23.28-alpha 发布后在本机做真机验收，发现那一批的睡眠修复并没有生效——合盖睡眠仍要等守护进程 30 秒超时。顺着这条线查到的根因比 0.23.28 的假设更深一层：守护进程用来识别系统电源消息的三个常量，从第一个版本起就一直没被初始化。本批修这个根因，订正此前几条说明，并加上防回归检查。

### Fixed

- **睡眠 / 唤醒通知此前从未生效，现在第一次真正生效**：系统进入睡眠前会通知各个程序，程序确认后系统才入睡；唤醒后系统也会再通知一次。守护进程收到「即将睡眠」通知后要向系统确认，并按策略做睡前处理（释放风扇接管；在 macOS 26 及更早系统上按策略睡前停充）；判断「这是哪一种通知」靠三个常量。此前这三个常量声明在守护进程启动流程的「常驻」一步之后，而那一步永不返回——它们在守护进程运行期间一直是 0。通知确实收到了，却因为「类型对不上」被全部忽略：不确认，也不做睡前处理、不写日志。结果系统每次合盖睡眠都要等守护进程确认超时（30 秒）才能入睡（系统日志里是 `cellar-daemon timed out(30000 ms)`）。此问题自守护进程第一个版本起即存在。现在这些声明移到了启动流程之前。
- **「维护充满通知监听」此前注册无效，现在生效**：0.23.25 引入的这条通知，用来在系统发起维护充满时立即重新评估策略。此前它注册时通知名为空（与上一条同一原因），从不触发。识别维护充满的主路径自 0.23.26 重写指纹后一直是行为指纹（越限持续约 5 分钟即识别），所以影响只是响应变慢。现在通知名正确注册；系统是否会在每次维护充满时发出这条通知，仍以 0.23.26 的实证为准（只在上升沿发一次、可能发生在 DarkWake 内）。

### 订正

- **0.23.28-alpha 说明的第一条**：其中对「此前」的描述（确认可能晚于系统的 30 秒期限、整次睡眠被拖满 30 秒）属实；但成因不是那一条设想的收尾工作停滞或主线程繁忙，而是回调根本没有处理消息。0.23.28 加的独立线程、有界等待和诊断行都保留；本版之后睡眠通知才第一次真正生效。
- **0.23.25-alpha 说明里的「系统通知快路径」**：这一路自引入起就没有注册成功（通知名为空）。维护充满的实际识别要到 0.23.26 重写指纹之后才由行为指纹承担——0.23.25 当版的指纹首条件本身不可达（见 0.23.26 说明），当时实际由「校准疑似」识别错位兜底。
- **0.23.26-alpha 说明里对「守护进程回调未触发」的归因**：当时归因于通知只在 DarkWake 内发出；实际原因是注册无效（通知名为空）。注册有效之后是否每次都能收到通知，仍取决于系统。

### Changed

- **守护进程启动时新增自检**：核对上述常量与通知名是否就绪，结果写入 daemon.log——就绪时一行「启动自检通过」；未就绪时记 fault 级日志并写「启动自检失败」，守护进程继续运行（限充管理不受影响，只是相应的通知不会生效：常量未就绪影响睡眠 / 唤醒通知，通知名未就绪影响维护充满通知）。
- **测试工具新增防回归检查**：守护进程入口文件里，全局声明若排在启动流程的「常驻」一步之后，检查会失败并列出行号（带修饰符的全局要求更严——必须排在第一条启动语句之前）；三个常量的数值也钉为系统定义值（入口文件与启动自检所用值各钉一处）。本批场景数 1111 → 1115。

### 安装与升级

- **本批守护进程有变更：升级后需重装守护进程**。重装之前，正在运行的旧守护进程继续按旧行为工作，限充管理不受影响；但旧进程一旦重启（例如重启电脑），会因签名钉扎失配被系统拒绝启动——届时守护进程节出现黄色提示行（App 升级后签名失配形态），点「重新注册守护进程」一键修复即可（0.23.22 既有功能）。想提前处理：在守护进程节先「卸载守护进程」再「安装守护进程」，或在终端重跑安装命令。
- dmg 拖拽 / zip 解压覆盖 / Sparkle 应用内自动更新均可。

## [0.23.28-alpha]

> 背景：承接 0.23.27-alpha 那轮全维度代码审查，本批是第二批——修复上批留待下一批的「睡眠钩子失效」，并带上调查中新发现的一条风扇误判。上批留下的另一条（macOS 27 上充电热保护未接线）仍留待下一批，它需要真机温控验证。

### Fixed

- **守护进程确认「可以睡眠」不再等待自身收尾工作**：系统进入睡眠前，守护进程收到「系统即将睡眠」通知后要先做几件事（释放风扇接管；在 macOS 26 及更早系统上按策略睡前停充），再向系统确认。此前这几件事在通知回调里同步做完才确认，而且通知与定时任务共用主线程——这段操作一旦在睡眠过渡期停滞、或主线程正忙于一次较长的节拍，确认就可能晚于系统的 30 秒期限，整次睡眠被拖满 30 秒（系统日志里是 `cellar-daemon timed out(30000 ms)`）。现在电源通知由独立线程处理，确认最多等待 1 秒：操作在 1 秒内完成则照旧「先完成后确认」，超时则照常确认、操作转后台继续（晚到无害——唤醒后会全量重估）。macOS 26 及更早系统上「睡前停充」的语义保留。本机 2026-12-24 曾出现当天 14 次睡眠守护进程确认全部超时；逐次成因无法定论（当天另有其它程序同样超时），本修复把「确认」与守护进程自身工作解耦，对各类停滞都成立。
- **风扇停转时不再被误判为「崩溃残留」**：部分机型的固件在风扇停转（低温静息）时，风扇模式键的值为 3——这是系统状态，不是守护进程写入的。此前守护进程（在已配置风扇时）按「非 0 即残留」处理：每次睡眠、启动、退出都多写一次 SMC、记一条假的「疑似崩溃残留」告警，并可能短暂扰动系统风扇模式；`cellar doctor` 则在风扇配置开启时误标「策略介入中」，关闭或读不到配置时误报 WARN「疑似残留」。现在只有守护进程自己写入的解锁值 1 才按残留处理；其它未知值只记录、不写入，`cellar doctor` 对它们的提示也不再承诺「重启可清理」；对停转态显示「系统停转态——低温静息」。

### Changed

- **daemon.log 新增电源诊断行**：电源通知注册自检（注册成功，或失败的原因）、每次睡眠 / 唤醒的处理耗时、以及「跨睡眠观测」（两个节拍之间是否睡过去、期间有没有收到电源通知）。若「跨睡眠观测」一行写着「未观测到任何电源通知」，说明睡眠钩子可能失效，请连同 daemon.log 反馈。

### 安装与升级

- **本批守护进程有变更：升级后需重装守护进程**。重装之前，正在运行的旧守护进程继续按旧行为工作，限充管理不受影响；但旧进程一旦重启（例如重启电脑），会因签名钉扎失配被系统拒绝启动——届时守护进程节出现黄色提示行（App 升级后签名失配形态），点「重新注册守护进程」一键修复即可（0.23.22 既有功能）。想提前处理：在守护进程节先「卸载守护进程」再「安装守护进程」，或在终端重跑安装命令。
- dmg 拖拽 / zip 解压覆盖 / Sparkle 应用内自动更新均可。

## [0.23.27-alpha]

> 背景：对 0.23.26-alpha 做了一轮全维度代码审查（代码通读 + 本机日志取证 + 与同类工具对标），没有发现安全漏洞，但找出一批「静默失效」型问题——没有崩溃、没有可见报错，功能却在悄悄退化。本批修复其中确定性强、改动面小的七条；另两条更重的（macOS 27 上充电热保护未接线、睡眠钩子失效）需要真机睡眠验证，留待下一批。

### Fixed

- **风扇「CPU 表面温度」温控源在守护进程重启后不再被重置**：此前把温控源设为 CPU 表面温度（含其阈值与滞回）后，守护进程每次重启（重启电脑、升级、异常重拉）都会把这三项在内存里悄悄重置为默认的「电池温度」——表现为重启后风扇不再按 CPU 温度介入；此后任意一次策略保存（改上限、日程切换等）还会把重置值写回配置文件。现在重启后完整保留。温控源本就是「电池温度」的用户不受影响。**此前设置过「CPU 表面温度」的用户请注意**：配置文件一旦被重置值覆写，原设置就无法找回——升级后请到设置里检查一次温控源、阈值与滞回，如显示为「电池温度」请重新设置。
- **守护进程启动后不再因一次瞬时读数故障误判「本机不支持 CPU 表面温度源」**：探测时若 SMC 出现一次传输故障，此前会被当成机型事实并锁存到进程退出，CPU 表面温控长期降级、重存配置被拒。现在传输故障不下结论（最多重探 3 次），SMC 连接自愈重建后也会复核一次。
- **异常转速读数不再让菜单栏 App 崩溃、`cellar doctor` 崩溃或状态回包失败**：风扇键返回 NaN / 无穷值位型（未上电或未填充的键常见）时，此前菜单栏状态行的风扇格和 `cellar doctor` 的风扇行会直接崩溃；守护进程侧则会把该值锁存，导致此后一段时间内每次状态查询都失败。现在非有限值一律按「读数无效」处理；App / CLI 里 6 处转速取整也改为安全转换（面板与 `cellar status` 显示 `?`，`cellar doctor` 显示「读取失败」）。
- **配置文件损坏不再悄悄回落到 80%**：`policy.json` 存在但读不出或内容非法时，此前只有一条 info 级日志，守护进程按默认的 80% 上限继续运行（若原本设的是 60%，等于上限被悄悄抬高）。现在记 error 级日志并写入 daemon.log，说明原因与处置。文件不存在（首次运行）仍按预期使用默认策略。
- **策略保存失败留下持久痕迹**：守护进程已应用新设置但写盘失败时（磁盘满、目录权限被改等），此前只有一条系统日志；现在同时写入 daemon.log，并明示「守护进程重启后将回到旧值」。
- **风扇键格式不符的机型不再每 10 秒刷一条报错**：某扇风扇的转速上下界键与预期格式不符（机型事实，进程内不会变）时，此前每个风扇节拍都重新探测并重复记同一条 error（一天约 8640 条）。现在判定后不再重探，只在结论形成时记一条。

### Changed

- **转速与温度的非有限读数统一按无效处理**：面板上此前可能显示成 `nan` 的温度格，现在按「读数不可用」处理（隐藏或显示「—」，与键缺失时的既有表现一致）。
- **测试工具新增场景总数地板**：`CellarCoreCheck` 此前只按失败数判定通过——某个场景域的注册若被误删，场景数下降仍报「全部通过」。现在场景总数低于地板即非零退出。本批场景数 1067 → 1091。
- **快照工具新增「非有限转速防崩自检」**（3 例，不产生 golden 基线）。

### 安装与升级

- **本批守护进程有变更：升级后需重装守护进程**。重装之前，正在运行的旧守护进程继续按旧行为工作，限充管理不受影响；但旧进程一旦重启（例如重启电脑），会因签名钉扎失配被系统拒绝启动——届时守护进程节出现黄色提示行（App 升级后签名失配形态），点「重新注册守护进程」一键修复即可（0.23.22 既有功能）。想提前处理：在守护进程节先「卸载守护进程」再「安装守护进程」，或在终端重跑安装命令。
- dmg 拖拽 / zip 解压覆盖 / Sparkle 应用内自动更新均可。

## [0.23.26-alpha]

> 背景：0.23.25 的「系统维护充满」感知在首次真机事件（2026-12-07）验收未过——用户报障「合盖拔电一段时间后再插电，80% 上限失效、持续充电到 100%」。daemon.log 450 拍轨迹重建 + powerd 日志定案：过充的物理原因确为 macOS 维护充满（域文件全程等于用户上限，限充政策在 powerd 层被系统有意挂起——任何限充工具都无法在系统层对抗，这一部分不是 Cellar 的缺陷）；Cellar 的缺陷在于**没有识别出来、也没有正确处理**——① 行为指纹首条件「域读回 == 100」对真实事件不可达（域从头到尾不被覆写）；② 系统通知只在 0→1 上升沿 post 一次、且 post 发生在 DarkWake 内，守护进程回调未触发；③ 识别状态不持久化而心跳看门狗按墙钟计时，合盖睡眠后被误判「心跳停摆」自杀重启、内存态清空。实际兜底承接的是电量 ≥95% 才进入的「校准疑似」识别——横幅把系统维护充满标成了校准。本批按真机轨迹重写判定：行为指纹为主路径（域签名一致 ∧ 外接 ∧ 充电 ∧ 电量越限持续 10 拍），系统通知降为受配额约束的快路径（探针实证：同命名空间的通知非特权进程可 post、无按名 ACL——不能当不可伪造的权威信号）；另修三项配套问题——校准识别让位（两横幅不再并存、不再错位标注）、看门狗改清醒时钟、daemon.log 行首时间戳；并做两处零语义整理（daemon.log 自写段迁 `DaemonCore+Log.swift`、判定纯函数段拆 `MaintenanceFullCharge+Evidence.swift`——两个超行数文件回到纪律内）。code-reviewer 评审收敛 **APPROVE**（评审驱动的修订：mode 关断后读回臂不可达致域签名锁存陈旧 → 惰性臂；每轮进入清违规计数会饿死 strike 链 → 进入配额；外接着睡眠被墙钟误报超时 → 外接锚 + 清醒时钟；系统通知可伪造 → 通知与指纹共用配额）+ 本轮增量（让位接线、两段迁移、版本联动）**APPROVE**（P3×1 断言消息文本随批订正）；发版前增量两次 **APPROVE**（校准页文案 / CHANGELOG、快照语言头注；P3×6 措辞修订随批）。**daemon 行为批——daemonVersion bump 0.23.25-alpha → 0.23.26-alpha（wire 零 schema 变化）：升级需重装守护进程**。门禁：CellarCoreCheck 1067 场景 2849 断言全绿（+22 场景 +149 断言：真机轨迹回放、退出证据三态矩阵、进入配额、清醒时钟、接线源钉）、swift build -c release 零警告（独立目录从零构建）、xcodebuild BUILD SUCCEEDED 警告 0、状态机行覆盖 93.00%、l10n 516 键不变、快照：MaintenanceBanner golden 6 张以 CI snapshot-regen 权威产物入库，CI macOS-26 全部 job 通过（对比 job 自 0.23.25 发版起首次转绿）；本机基线 42 过 / 390 失败（主要是本机英文渲染与入库中文 golden 的语言差，历史健康态数字；本机 --regen 产物不得入库）、红线 Topoff.swift / CalibrationCoexistence.swift 零 diff。CFBundleVersion 2326 历史精确查零碰撞。CHANGELOG B7-2 行腐蚀（此前 7 次同位复发，第 8 次在本批发版前再现）根因定位（高置信；hook 在回合结束时的实际执行无法从回合内直接观测，该环节如实登记为未观测）——证据链：① Prettier 3.9.6 对发版前内容复现，输出与现场腐蚀逐字节一致；② 编辑环境配置中注册有「回合结束时对编辑过的 Markdown 执行 prettier --write」的 hook（PostToolUse 累积 + Stop 冲刷，均为启用状态）；③ 文件 mtime 与上一回合结束时刻吻合，且工作树文件恰为 Prettier 输出态。机制：该行同行两个单波浪号被解析为删除线并规范化为双波浪号；此前归因的「发版 commit 后静默漂移」实为回合结束时刻。仓库脚本 / CI / 本仓库代码对 CHANGELOG 无写面（既有排查结论不变）。本批把该行三对波浪号改为转义写法：GitHub 渲染不再把中间一段误显为删除线，且文件对 Prettier 逐字节稳定，腐蚀触发点移除；哨兵实验收官（哨兵自创建起全程完好）。登记：①配额耗尽（24 h 内 3 次）后不再退让、交回既有 strike/降级链——此时校准识别同步让位，不再有 ≥95% 兜底；②真机验收待下一次系统维护充满事件（上次充满 2026-12-07 → 预计 2026-12-28 前后的首次电源变化；期间手动校准会刷新「上次充满」而推迟该事件）；③`DaemonCore.swift`（1469 行）与 `CellarCoreCheck/MainEntry.swift`（2990 行）存量超 800 行硬上限，非本批引入、未处理；④快照语言事实订正：入库 golden 的语汇为中文（CI macOS-26 渲染，job 已设 AppleLanguages=en 而结果不变）——0.23.25 的 6 张 MaintenanceBanner golden 是本机英文版误入库，main 的 CI 对比 job 因此自 0.23.25 发版起失败，本批换 CI snapshot-regen 权威产物修复；本机 macOS 27 工具链渲染英文，本机约 390 项快照失败主要是语言差（该分布无法排除叠加的字体栅格差）；本批中途「golden 实为英文」的一次订正取样有偏，已订正。

### Fixed

- **系统维护充满识别按真机行为重写**：此前 0.23.25 的识别在真实事件中整条不触发——面板照常显示限充管理中，实际却持续充电到 100%（实际由「校准疑似」识别在 95% 之后兜底，横幅语义错位）。现在以行为指纹为主路径：域值与写入一致 ∧ 外接 ∧ 充电 ∧ 电量超过「上限 + 2」持续 5 分钟即识别（12-07 真机轨迹回放：首个越限拍起第 10 拍进入），不再依赖「域被改成 100」这一实际不发生的条件，也不依赖只在上升沿发一次的系统通知。想避免系统接管，在 Cellar 里校准一次即可（手动触发即可，间隔短于 21 天——「上次充满」刷新后系统不再自行发起）。
- **退让退出按逐拍证据判定**：系统按上限停充 / 充满完成（连续 2 拍确认——插电口 1 拍抖动不误退）即恢复执法并重申上限；另设「外接累计 2 小时」超时兜底（只计外接着的时间，合盖睡眠不计时）。
- **两横幅不再并存**：维护充满退让期间校准识别让位（识别态清零），面板只显示「系统维护充满进行中」一条，充满退出后不再残留「校准疑似」的错位标注。
- **守护进程合盖睡眠后不再误判「心跳停摆」**：心跳看门狗三处时间输入改用清醒时钟（不含睡眠时长）。此前合盖睡眠期间墙钟照走，醒来即被误判「心跳停摆」而自杀重启，内存中的识别状态随之丢失、重新走识别窗。
- **守护进程日志带时间戳**：daemon.log 每行行首新增本地时间（yyyy-MM-dd HH:mm:ss），事后取证不再需要靠系统日志旁证推算时刻。

### Changed

- **维护充满横幅时长表述修正**：「预计 15-25 分钟」改为「通常约 1 小时」——12-07 真机事件 80 → 100 用时约 64 分钟，之后另有「100% 仍报充电中」的尾段。
- **退让进入配额**：24 小时内最多进入 3 次（通知与指纹共用）。真实维护充满约 21 天一次；短时反复进入更像是持续性的「充电代理无视上限」形态或伪造通知，此时不再退让，交回既有的违规计数与降级链，并记一条告警日志。
- **校准页引导补充手动方式**：此前只提「开启自动校准」一种方式。现说明两次充满的间隔短于 21 天（建议 14 天）即可避免系统维护充满——手动校准或自动校准都可以；并说明若已被系统接管，面板会显示「系统维护充满进行中」，充满后自动恢复限充。

### 安装与升级

- **本批守护进程有变更：升级后需重装守护进程**。升级后若守护进程节出现黄色提示行（App 升级后签名失配形态），点「重新注册守护进程」一键修复即可（0.23.22 既有功能）；也可在终端重跑安装命令。重装前旧守护进程继续正常工作，限充管理不受影响。
- dmg 拖拽 / zip 解压覆盖 / Sparkle 应用内自动更新均可。

## [0.23.25-alpha]

> 背景：用户真机报障「限充 75% 仍在持续充电」——powerd 日志铁证定位根因：macOS 27 powerd batterygauging 在电池距上次充满 ≥21 天（实测阈值 20.9 天不触发 / 21.0 天触发）且插电时，自动发起「维护充满」（Charge To Full override → SOC limit 充电上限政策被系统有意挂起 → 充电代理把上限覆写为 100 → 物理充满校准电量计）。Cellar 域写 75 正确但缠斗逻辑上赢不了，用户此前只能拔充电器或停用再启用。方案 plan-reviewer 一轮 **REVISE**（2 P1：退让态域读回数据流自相矛盾致恢复退化为 2h 超时；App 恢复写回路未设门会打破「不抢域写」语义——全数折入修订 R2）后 **PASS**（终审再收 P3×5）；code-reviewer 全审 **APPROVE**（P2×1 角点加固 + P3×1 单一真相提取随批顺手落为 commit 4，P3×1 登记不修）。**daemon 行为批——daemonVersion bump 0.23.16-alpha → 0.23.25-alpha（wire 仅追加可选字段，decodeIfPresent 兼容）：升级需重装守护进程**。门禁：1045 场景 2700 断言全绿（+18 场景 +52 断言：维护充满域 48 + 恢复门 4）、l10n 514→**516**、快照 384=384 失败名单逐行 diff 空 + 新增 MaintenanceBanner golden 6 张入库、xcodebuild BUILD SUCCEEDED 警告 0、红线 Topoff.swift 纯函数本体零 diff + 26 执法段零触及实证。R1 探针：通知名在 powerd 二进制 strings 实证 + 管线自测全通；`com.apple.system.powersources.*` 命名空间 notifyd 对非特权客户端不扇出的发现如实登记（真实 post 侧 root 有生产旁证，行为指纹保底 ≤90s 使架构对该发现鲁棒）。CFBundleVersion 2325 历史精确查零碰撞。登记：CHIE 硬对抗 escape hatch（检出维护充满时可选硬停充，默认关——系统会反复 retry、电量计校准可能永不完成）；last-full-date 读位待 IOKit 新键；suppressed 锁存与维护态并存的面板消歧深化。

### Fixed

- **限充上限失效不再失控（系统维护充满感知与退让）**：macOS 在电池约 21 天未充满时会主动发起一次「维护充满」——暂停一切充电上限直充到 100% 以校准电量计，且充电上限政策在系统层被有意挂起，任何限充工具都无法在系统层对抗。此前该过程完全不可见：面板照常显示限充管理中，实际却在持续充电直至充满。现在守护进程感知该过程（系统通知快路径 + 行为指纹保底 ≤90 秒双通道），期间暂停与系统的域写竞争、违规计数与恢复写（不再误报误降级），面板显示「系统维护充满进行中」横幅说明原因与预计时长（15-25 分钟），充满后自动无缝恢复限充管理，全程无需任何手动干预。
- **维护充满期间的误报防线**：该过程不再触发「充电抑制」误判升级（此前缠斗被系统的间歇覆写反复打断计数，既不降级也无任何可见提示——本批同时补上「域一致但充电不收敛」这一不可见形态的感知面）。

### Changed

- **校准默认间隔 30 → 14 天**：低于系统 21 天维护充满触发阈值（留 7 天余量）。开启自动校准后，充满在 Cellar 控制下完成（有可见性、有流程），系统的「上次充满时间」随之刷新，系统就不再抢占——防复发正道。校准页新增说明引导；已有用户已显式设置的间隔不受影响。
- **守护进程日志新增维护充满轨迹**：进入/退出让位、读回采样、超时兜底均持久化落盘可事后溯源。

### 安装与升级

- **本批守护进程有变更：升级后需重装守护进程**。升级后若守护进程节出现黄色提示行（App 升级后签名失配形态），点「重新注册守护进程」一键修复即可（0.23.22 既有功能）；也可在终端重跑安装命令。重装前旧守护进程继续正常工作，限充管理不受影响。
- dmg 拖拽 / zip 解压覆盖 / Sparkle 应用内自动更新均可。

## [0.23.24-alpha]

> 背景：整理批（工程债七项一车清收——0.23.22/23 两批发版后与用户对齐的登记清单，零功能变化意图）。方案 plan-reviewer 一轮 **REVISE**（2 P1 断言联动漏路由——源钉-10 contains 钉与热修-医生-1 连续子串在新文案下必红，全数折入修订）后通过；code-reviewer 全审 **APPROVE 0 P0-P3**（四项落地偏差均独立核验核准：.map→.flatMap 编译强制、os.Logger privacy 尾参删除、commit 1 amend 修 App 编译面、doctor 文案两行化）。**App-only 批——daemonVersion 常量不动（0.23.16-alpha）：wire schema 零变化，daemon 代码零触及**。门禁：1027 场景 2648 断言全绿（持平）、l10n 513→**514**（+1 键——reRegister 短路错误文案）、xcodebuild BUILD SUCCEEDED 且 **internal(set) 警告根除**（0.22.2 起三年既有警告源清零）、快照 384=384、红线双锚原样 + daemon 侧 encode 六文件零触及实证。**腐蚀排查**：七路静态排查全排除（zcode hooks/git hooks/shell history/打包脚本/CI/xattr/文件监控进程）→ 未定位；建立哨兵实验（未跟踪 CORRUPTION-SENTINEL.md 三方基线入档，跨会话观测）+ checkout 惯例永久化。CFBundleVersion 2324 历史精确查零碰撞。登记：daemon 侧状态文件编码 sortedKeys 确定化（五处——需 daemonVersion bump 行为批）；doctor CLI 端 stale-pin 真判定（收益低或永不立项）；reRegister 短路分支不调 refresh（后续统一「失败后刷新」可考虑）；AppSide load() .info 打点分级（同纪律后续整理批）。

### Fixed

- **面板「重新注册守护进程」失败诚实停链**：卸载旧注册失败时立即中止并上屏明确错误（此前静默继续重注册，失败态下可能产生混乱中间状态）——旧行为退役，新行为 = 停链 + 可操作文案。
- **升级后签名失配检出可事后溯源**：检出与重注册触发升级为持久化日志级别（此前 info 级不入盘，事后无法检索——0.22.2 起同类排查教训收口）。

### Changed

- **doctor 指引双层化**：守护进程反复启动失败的修复指引改为「首选打开 App 面板——升级后失配形态有『重新注册守护进程』一键修复；仅当面板无该提示（真 BTM 记录损坏）才用 resetbtm 重锤」——避免对失配形态误用 resetbtm 反清全部良性 BTM 记录（0.23.22 登记项收口；CLI install 失败指引同款双层化）。
- **配置文件写入形态确定化**：充电方案捕获与 App 偏好存储的 JSON 写入启用键排序（此前编码键序跨进程逐次漂移——0.23.20/21 取证定案的不确定形态根除；存量文件无需迁移，语义比较本已免疫）。
- **打点分级**（0.23.21 纪律推广）：面板打开周期打点降 debug 级（Console 常规视图零噪音）；异常链路（检出/重注册/失败）error 级取证主通道。

## [0.23.23-alpha]

> 背景：用户 dogfooding 实证 0.23.16 B8 迁移（MenuBarExtra → NSStatusItem + NSPopover）真机回归——面板弹出后点击其他应用不收起，须再点图标才消失。根因：LSUIElement accessory 应用点击状态项不激活 App → popover 窗口从不成为 key window → `.transient` 的「点击外部收起」（挂宿主激活态/关键窗口流转）全程哑火；`:31` 注释「.transient = 点击外部自动收起——MenuBarExtra .window 原行为」是未经真机验证的假设（B8 必验面①-④恰未列此维度，漏网）。方案 plan-reviewer 一轮 **PASS**（2 P2 全采纳：R6 证据链失实修正——SPM 门不编译 App target、`activate(ignoringOtherApps:)` 自 macOS 14 SDK deprecated、API 定版无参 `activate()`；§1.3 走查拆两层时序——主修复验证不后置发版；3 P3 采纳）；code-reviewer 全审 **APPROVE**（0 P0-P3，逐字核对任务书 + 3 文件名单终证零方案外触及）。**App-only 批——daemonVersion 常量不动（0.23.16-alpha）：wire schema 零变化，daemon 代码零触及**。门禁：1027 场景 2648 断言全绿（零新增持平）、golden 384=384（A/B stash 对比 diff 空）、l10n 513 零变化、xcodebuild BUILD SUCCEEDED（ci.yml scheme 形态——裸 xcodebuild 三连败为环境态 CoreSimulator 版本失配，如实登记）、红线双锚原样。**发版前真机硬门**：点其他应用 / ESC / Cmd+Tab 三步收起实测全过（macOS 27.2，R1 同步 activate 弹回风险证伪定案）。CFBundleVersion 2323 历史精确查（plist 键值形态）零碰撞。登记：PanelSections.swift:298 旧 deprecated activate 形态清理后续批候选（本批新代码不沿袭）；B8 必验面补登 ⑤（点击外部/ESC 收起）；CHANGELOG ~→~~ 腐蚀第 5 次同位置复发（发版前 checkout 已清除，腐蚀源仍未定位）。

### Fixed

- **菜单栏面板「点击外部自动收起」修复**：`togglePopover` show 分支补激活三连（`NSApp.activate()` → popover 窗口 `makeKey()`）——`transient` 收起机制从此武装。现在面板弹出后：点击其他应用窗口、Cmd+Tab 切走、按 ESC，面板均自动收起（修复前三者全部无效，只能再点图标）。单咽喉点改动，左键与右键菜单「打开面板」两条路同时获益；右键快捷菜单、图标 toggle 通路零触及。
- **副作用说明**：面板打开期间 App 处于激活态——若主窗口恰好开着会被带向前台（同类菜单栏工具通行行为，方案评审已声明接受）；面板收起后激活态残留至下一次外部交互，无可感面。

## [0.23.22-alpha]

> 背景：2026-11-11 daemon 失联事故的产品缺口修复批。事故定案：App-only 升级链（0.23.18→21 四轮换包）期间 BTM 记录钉扎的 daemon 二进制 cdhash 停留在 register 时刻（0.23.18 包），每个 release 的全新构建产生新 ad-hoc 签名 cdhash 而无人重注册——运行中的老 daemon 进程于心跳看门狗自杀后，launchd 重拉磁盘新二进制即被内核代码签名监视器以 Launch Constraint Violation 当场击杀（EX_CONFIG 78 每 10s 失败循环；`.ips` termination 域 CODESIGNING 定谳）。手工「卸载→安装」修复成功后开工本批：把面板从「笼统失联」升级为「精确诊断 + 一键修复」。方案 plan-reviewer 两轮审至 PASS（一轮 REVISE 2 项全采纳：P1 settingsOpened 闩锁致 pending 引导在 reRegister 路径静默断链——入口显式复位；P2 场景标签分配钉死）；code-reviewer 落地前全审 **APPROVE**（0 P0/P1/P2，2 P3 随 commit 4 收口：文件头注记推进 + reRegister/refresh 事后取证打点）。**App-only 批——daemonVersion 常量不动（0.23.16-alpha）：wire schema 零变化，daemon 代码零触及**。门禁：1025→**1027 场景全绿**（+2：解析器 BTM-7 一标签 4 检 + 真值表随批-3 一标签 8 行；check 断言 2636→2648）、golden 384=384、l10n 511→513（两新键双语）、打包产物启动实证、三断言。CFBundleVersion 2322 历史精确查（plist 键值形态）零碰撞。登记：doctor 检查 9 的 resetbtm 指引对本形态是误导性重锤（BTM 记录未损坏）——「doctor 文案按形态再分流」后续批候选；unregister 腿失败短路后续批候选；stale-pin 检出方向性注记（只看版本不等不看方向）。

### **⚠️ 「升级免重装」措辞边界修正（覆盖 0.23.18–0.23.21 各条同款表述）**

- **免重装的准确边界**：daemonVersion 常量不动只保证 **wire 协议兼容与运行中进程不受扰**——**不等于升级后无需重新注册**。BTM 钉扎的是 register 时刻的 daemon 二进制 cdhash，而每个 release 都是全新构建（ad-hoc 签名 cdhash 必变）；daemon 进程一旦重启（心跳看门狗自杀 / 崩溃 / 重启机），launchd 重拉的新二进制与旧钉扎失配即被拒（EX_CONFIG 78）。此前各批「升级免重装」在 daemon 进程恰好未重启时成立；2026-11-11 事故是该假设的破绽实证（speculative spawn 曾侥幸绕过约束一天，属假愈面）。
- **0.23.22 起的正确操作**：升级后 daemon 若失联，面板守护进程节将呈精确行「检测到 App 升级后守护进程启动被系统拒绝（签名钉扎失配）」+ **「重新注册守护进程」一键修复**（程序化复刻手工卸载→安装路径，含 3s 退避防 bootout 清理竞态）；授权完成后自动恢复。

### Added

- **升级后 daemon 签名失配（stale-pin）精确检出**：`launchctl print` 输出新增解析 `parent bundle version`（BTM register 时刻的父应用版本）——与当前 App CFBundleVersion 比对 + spawn 失败特征（复用 0.20.1 起产线的 EX_CONFIG 特征行解析器），五条件纯函数 `stalePinSuspected` 判定（已启用 ∧ App 托管 ∧ spawn 反复失败 ∧ 版本双已知且不等）；解析失败/版本未知/手工路线/运行中假愈态（speculative spawn）全臂降级不误报——8 行真值表逐行钉死（2026-11-11 事故回归门）。
- **面板一键重注册**：守护进程节损坏形态行内二分——版本失配时呈精确文案 + 「重新注册守护进程」按钮（注销旧 BTM 记录 → 3s 退避 → 重新 register → 既有授权引导 + 120s 轮询回路自动接管）；通用损坏行原文案不动（resetbtm 指引仅适用于真 BTM 损坏形态）。
- **事后取证打点**：reRegister 触发与 refresh 判定三输入（stalePin/parentVersion/ownVersion）入 os_log——同类事故 `log show` 一次可溯源。

## [0.23.21-alpha]

> 背景：整理批（技术债清收——0.23.17-20 四批评审登记项集中收口，零功能变化）。方案 plan-reviewer 两轮审至 PASS（P1 isActive 上提漏源钉-4 断言联动登记；P2 拆分行数预估修正）；code-reviewer 快审 **APPROVE**（0 问题——拆分字节级保真 + 残留 byte 比较受害者全仓排查零命中）。**实施期重大发现**：Foundation JSONEncoder 在 `-O` 优化下**同二进制同进程逐次输出两种键序**（探针零项目代码独立复现：解释器 3×300 零漂移 vs swiftc -O 5 进程各 7-9/300 摇摆）——0.23.20 根因叙事修正（非跨二进制恒定两形态，而是任意 -O 二进制概率性两形态；语义比较修复对任意漂移免疫，真机验收通过自证）；拆分引爆的 0.23.20 两条归一断言间歇红经主代理裁决选项 A 升语义域后恢复确定性全绿（44+ 连跑零失败）。**App-only 批——daemonVersion 常量不动（0.23.16-alpha）：升级免重装**。门禁：**1025 场景全绿**（拆分前后标签数不变 / check 断言 2635→2636 仅增源钉-10 注册行反钉 1 条；独立复跑 5 连绿 + 审查侧 4 连绿）、golden 384=384、l10n 511 零变化（两键值参数化）、打包产物启动实证、三断言。登记：ProfileDomain 拆分后 650+322 双文件（源钉面拆分含 MainEntry 注册完整形态——0.23.20 评审实证的静默丢失面正面封堵）；`.sortedKeys` encoded 确定化登记为后续批候选；CFBundleVersion 2321 无历史碰撞。

### Changed

- **充电方案取证装具分级**：正常链路打点（启动/推进/派发/完成）降为 debug 级（Console 常规视图零噪音——缺陷已根治 + 回归门兜底，取舍如实登记：正常链路放弃事后检索），**中止/复核异常打点保持 error 级**（再发异常的唯一事后取证主通道不变）。
- **统计页趋势卡门槛常量单源化**：「N/90 天」「1000 循环阈值」文案内嵌数字参数化（位置参数跨语言语序钉死）——阈值常量（90/1000）从此只在 Swift 单源，调阈值不再需要同步双语 2×2 文案位；渲染输出与旧版逐字节相同。

## [0.23.20-alpha]

> 背景：0.23.18 真机切换中止缺陷的**真修复批**（根因由 0.23.19 取证装具 + 三探针定位）。方案 plan-reviewer 三轮审至 PASS（首轮 1 P1 既有断言联动未登记 + 2 P2 os_log 截断/场景基准二进制相关；二轮新 P1 拆分缺 MainEntry 注册的静默丢失面——采纳 b 路线本批不拆文件豁免登记）；code-reviewer 快审 **APPROVE**（0 问题——方案-13 回归门 byte 恒不等前提钉/方案-14 二进制无关基准判别性实证）。**App-only 批——daemonVersion 常量不动（0.23.16-alpha）：升级免重装**。门禁：1021→**1025 场景全绿**（+4：方案-12..14 / 源钉-10）、golden 384=384、l10n 511 零变化、打包产物启动实证、三断言。登记：ProfileDomain.swift 915 行超 800 硬上限豁免（源钉面拆分含 MainEntry 注册完整形态登记后续整理批）；CFBundleVersion 2320 与 pre-Sparkle 时代 0.23.2-alpha 曾用键同值——功能面惰性（Sparkle 自 0.23.3 引入，在线用户 build 恒递增无比对面），如实登记。

### Fixed

- **切换「守护进程读回未收敛」中止——根治（0.23.18 缺陷闭合）**：根因 = **JSONEncoder 键序按 Swift 运行时反射字段序、跨二进制无契约**——daemon 二进制与 App 二进制对同一充电日程配置编出 byte 不同（语义完全相同）的串（`{"enabled":…}` vs `{"entries":…}`，三探针实证），Profile 的 byte 级 schedule 比较永不收敛 → 切换链恒发无害的 setChargeSchedule → 回包形态不变 → 每步重推导恒含同型步 → 收敛守卫如实中止。修复 = **语义比较**：schedule 域 diff 与 ✓ 读回判定改「解码后配置对象全等」（byte 形态彻底退出判定域；解码失败退 byte 比较保守不猜）；capture 写时归一（新捕获串统一 App 形态，存量旧形态串免疫免迁移）；链步下发 byte 透传零改动（daemon 解码校验幂等消化）。真漂移（条目/开关真不同）仍被守卫如实拦截；0.23.19 取证装具保留并在中止行补打双侧原串（截断策略 256+256+len）。

## [0.23.19-alpha]

> 背景：0.23.18 真机回归缺陷热修——**取证装具批**（缺陷未修、装具取证中，如实登记）+ 版本行词面歧义收口（用户第 4 次误读实证）。方案 plan-reviewer 两轮审至 PASS（首轮 3 P1 全文档级：matchReport 单源可得路径 / abortChain 快照落点不可执行 / 词面按字面落地会渲染「握手握手正常」缺陷串）；code-reviewer 快审 **APPROVE**（0 问题——零判定逻辑改动有删除行级实证：旧文改动恰 3 行全为 abortChain 签名联动）。**App-only 批——daemonVersion 常量不动（0.23.16-alpha）：升级免重装**。门禁：1020→**1021 场景全绿**（+1 源钉-9）、golden 384=384、l10n 511 零变化（值改键数不变）、打包产物启动实证、三断言。缺陷回溯：0.23.18 真机切换两方案（唯一差异 upperLimit 75→80，单步链）报「守护进程读回未收敛」中止而 ✓ 同时点亮——静态穷举全路径排除（daemon 回包组装恒 policy / 比较域单源 / XPC 独立连接 / 闭包捕获 / ✓ 读回派生），凶手为静态分析不可达的瞬态竞态；本批装具（profile-chain 通道六打点全 .error 持久化 + ABORT 全比较面快照 + abort 2s 后延迟复核）落地后用户复现一次即可定位（`log show --predicate 'subsystem == "com.cellar" AND category == "profile-chain"'`），0.23.20 真修。

### Fixed

- **切換中止缺陷取证装具（缺陷未修——如实登记）**：0.23.18 编排器全链路六类打点（chain start / advance 每步含 plan 步序 / dispatch / ABORT 全比较面快照八域布尔 + status 侧 18 字段现值 / finish / abort+2s 延迟复核收敛结论直落日志）——纯观测零行为变化；新 `MatchReport`/`matchReport` 纯函数出口（与 ✓ 判定 readbackMatches 同源比较域，private helper 一行未动）。

### Changed

- **面板版本行词面消歧**：「守护进程协议 0.23.16-alpha · App 0.23.19-alpha · 握手正常」→「**守护进程 0.23.16-alpha（协议兼容）** · App 0.23.19-alpha · 握手正常」——「协议兼容」括注紧跟 daemon 版本号，消除双数字并排的「版本落后/不一致」误读（App-only 批 daemon 协议版本恒滞后于 App 版本为设计常态，「握手正常」= 升级免重装成功态）。

## [0.23.18-alpha]

> 背景：产品增量第二批「多 Profile」+ 三随批（0.23.17 评审登记收口两项 + BTM 锚点漂移事故教训横幅）。上游调研 docs/plans/research-health-trend-profiles.md Part B（决策点全按建议锁定：九类旋钮全含 + diff 跳过 / v1「当前设置另存为」编辑形态 / 菜单预设区与 profile 区并存）。方案 plan-reviewer 两轮审至放行（首轮 2 P1：LED 链步 ControlAttempt case 已于 v1.10 M2 退役需恢复 + 失败清链无回调落点需 onFailure 钩子；二轮新引 P1 = 方案伪代码收敛守卫 defer 时序崩溃路径 + l10n 键数三处矛盾）；code-reviewer 落地前全审 **REQUEST CHANGES**（1 P1 编排器守卫二次序——八步满序链必误报「未收敛」+ 1 P2 dayString 非公历历法等价性失实 + 2 P3）随批收口（de178e0）后复核 **APPROVE**（0 P0 / 0 P1，八步满序链 FINISH 实证）。**App-only 批——wire schema 零变化、daemon 代码零变化、daemonVersion 常量不动（0.23.16-alpha）：升级零重装**。门禁：1000→**1020 场景全绿**（+20：方案-1..11 / 随批-1..2 / 源钉-1..8）、golden 失败集合 384=384 逐条零差异、l10n 491→511（+21 −1 双语全查绿）、打包产物启动实证、三断言。登记项：LED 隔离纪律偏离如实登记（轻路径 UI 直调面不写 lastAttempt 不变，仅 profile 链内 LED 步走 runControl 通道承载重试/横幅/单槽语义）；CFBundleVersion 2318 无历史碰撞（0.23.17 §2.7 键碰撞教训闭环自愈）。

### Added

- **多 Profile 整包切换（主项）**：App 侧参数快照集（九类旋钮：mode 总开关 / 上限+滞回 / 热保护 / 风扇 / 充电日程 / 校准调度 / MagSafe LED / CHIE 迟滞），切换 = 快照经既有命令**链式串行下发**——策略唯一真相仍在 daemon（policy.json 零触及），wire 零 schema 变化。**诚实 ✓ 语义**：活动标注由 daemon 读回匹配派生（非本地意图镜像——部分应用态不点亮 ✓，防意图漂移）；每步以最新读回重推导剩余计划 + 同值旋钮 diff 跳过（整链重做代价极小）+ 双收敛守卫（紧邻同型步中止 + executed ≥ 步型总数振荡中止，CellarCore 纯函数向量直测）。失败即停：链步失败落既有横幅三态（daemon 原文/stale 比对/连接态）、清链、重试钮重试失败步。八行模式转移矩阵与 daemon setLimits「恒切 active」语义逐行咬合（disabled→disabled 限值异值 = setLimits→disable 双步，亚秒级瞬态 active 执法窗如实登记）。入口三面（管理页列表行 / 菜单栏右键 profile 区〔与六档预设并存、空整区省略〕）；新建 = 当前设置另存为；删除两步确认；首启静默迁移捕获「默认」方案。语义边界如实呈现：日程窗内切换 = 临时覆盖（管理页提示行）；切换可能取消在轨一次性动作（入口禁用矩阵 busy+动作在轨双门）；切换触发日程边沿通知照常（知情信号）。
- **BTM 锚点漂移检出行（真机事故教训）**：「守护进程已启用 ∧ 路线未知 ∧ XPC 失联」特征态（0.23.17 事故形态——BTM 锚点被翻转到临时副本 bundle 后重启失联）现于面板守护进程节呈「疑似漂移」引导行，指引面板重装守护进程换锚。launchctl print 瞬态失败可能误报（行级提示如实登记，重开面板 refresh 自纠）。

### Changed

- **面板版本行三口径**：原「daemon 回报版本 · 期望协议」二元行被三次误读为 App 版本——改为三口径「daemon 协议 X · App Y · 握手态」，握手态词（已连接/失联/未知）随连接态变化；App 版本 About 页口径不变。
- **聚合核 DateFormatter 热路径退役（0.23.17 登记项收口）**：StatsTrend dayString/dayStringFromOrdinal 每样本新建 DateFormatter（滚动路径 ~87µs/次、迁移事务内 ~3.7s 放大）改 dateComponents 派生；**历法恒公历**（传入日历仅取时区——佛教历/和历等非公历系统用户 daily_health 日键制不漂移，行为面佛教历注入直测钉死）。

## [0.23.17-alpha]

> 背景：B1-B8 修复路标收官后产品增量第一批（调研 docs/plans/research-health-trend-profiles.md 三线证据：数据链/策略通路行号级调研 + 本机 42,017 行真实数据体检；五个设计决策点全按建议锁定）。方案 plan-reviewer 三轮审至 PASS（首轮 P0 = CFBundleVersion 派生算术错误 23017→如实 2317 且与本机调试键同键碰撞分析反转；二轮 = 图表扩档中段洞 105-179 天标签溢出 + 真机迁移验收被 dev 构建先行消费）；code-reviewer 落地前全审 **APPROVE WITH NITS**（0 P0 / 0 P1 / 1 P2 登记 / 4 P3 随批收 3）。**App-only 批——daemon 行为/协议零变更，daemonVersion 常量不动：升级零重装**（本批起纪律显式化，见 Changed）。门禁：969→**1000 场景全绿**（+31：统计40-63 / 医生-21..26 / 医生-源钉-1）、golden 失败集合 384=384、l10n 482→491（+9 `stats.trend.*`）、coverage 92.07%、打包产物启动实证、三断言。登记项：聚合核 formatter 热路径开销与 l10n 文案内嵌门槛常量双源随 0.23.18 收口；图表标签 ≥421 天地平线归 0.23.18（≥420→60 天步 + 扫描域扩 1-800）。

### Added

- **统计页电池健康趋势卡**：每日健康下采样地基（stats.sqlite **schema v3** 新增 `daily_health` 表——当日循环数最大值 / 健康度日最大值（nominal/design 厘百分点，MaxCapacity 键恒 100 失真故不参与）/ 当日上限众数钩子 / 样本数；既有 samples 一次性回填，保留窗 35 天之外的历史从此积累）+ 周桶中位数趋势带可视化 + **循环数轴阈值外推**（按近期速率预测到达 Apple 1000 循环阈值的时间）。**诚实边界（调研信噪比实证）**：健康度瞬时值日内摆动 ±4.5pp 而真实衰减为月级 -0.1~0.5pp——数字预测仅开放给单调的循环数轴；健康度序列以平滑趋势带呈现、不做斜率数字宣称。三态门槛：<14 天不渲染、14-89 天趋势带（副标题「N/90 天」积累提示）、≥90 天且 ≥13 完整周桶开数字外推；健康读数恒缺席机型不渲染零数据空卡。旧统计（电量/温度/功耗/容量四卡）不受影响；本机 35 天历史迁移后即可见趋势带。

### Changed

- **daemonVersion 纪律显式化——升级零重装（体验修正）**：`daemonVersion` 常量从此只在 **daemon 行为/协议变更**时 bump；App-only 批只 bump App marketing 版本（Info.plist / 打包脚本）。stale 门（版本握手）保持绿 → **升级 App 后控制指令立即可用，无需重装守护进程**。教训入纪律：0.23.16（App-only 批）误 bump 常量，升级用户控制指令全被 stale 门拦截、被迫面板重装。配套：doctor「版本矩阵」检查方向修正（App 版本超前于 daemon 协议版本 = PASS 如实展示「daemon 协议 X · App Y」，不再误 WARN「App 版本滞后」）；0.23.16 历史注释纠错（原「升级无需重装」结论与 stale 门事实相悖，如实改记）。CLI --version 与 daemon 协议版本同口径（0.23.16-alpha），App 版本（0.23.17-alpha）自此分轨。

## [0.23.16-alpha]

> 背景：修复路标 B8「菜单栏图标快捷预设批」——深审 2026-11-07 产品侧最大缺口收口（深审 P2 全部闭账）。方案经 plan-reviewer 两轮审核至 PASS（方案 A「contextMenu 挂 label」真机证伪——macOS 27 右键不呈现，方案 B（NSStatusItem 原生分流）定版）；落地期真机三连败收口（wire 锚点死代码 / 图标渲染管道 / 退出误杀，各随修随验）。959→969 场景全绿（+10：菜单预设-1..7 / 菜单源钉-1..3）；l10n 479→482 双语同步（+3 key：panel.menu.presets/capPercent/openPanel）；golden 失败集合 384=384 逐条零差异；coverage 92.07%。**App-only 批——daemon 本体逻辑零变化**，但四方版本联动使版本握手门生效：升级后控制指令需先在面板重装守护进程（只读监测不受影响）。**⚠️ 升级注意（0.23.16 真机实证）**：Sparkle/dmg 覆盖安装后守护进程二进制 cdhash 变化，BTM 锚定记录随之失效——若面板出现「BTM 记录损坏」横幅（守护进程反复 spawn 失败 / EX_CONFIG），按横幅指引在面板卸载→重新安装即可，无需 sfltool resetbtm（换锚重注册即愈，真机实证）。

### Added

- **菜单栏右键快捷预设菜单（B8 主项）**：状态栏图标右键弹出六档固定上限（60/70/75/80/90/100%）——当前值 ✓ 标注、section header「快速限充——设为固定上限（≠充满一次）」语义尾注、分隔线、「打开面板」「退出」；MenuPresetModel 模型层（CellarCore，禁用矩阵全判定：mode disabled ∨ actionActive ∨ busy 三门叠加；90/75/100 菜单专属不镜像面板——面板零改动纪律）；LimitPolicy 预检照面板先例（60 地板红线一致防御），预检失败经面板横幅上屏不静默；真机实测右键 75% → 主面板充电限制同步更新。

### Changed

- **菜单栏宿主迁移：MenuBarExtra `.window` 场景整体退役 → AppKit NSStatusItem + NSPopover**（macOS 27 上 SwiftUI contextMenu 挂状态项不呈现——方案 A spike 真机证伪）。左键 popover 面板与退役 MenuBarExtra 链逐项等价注入（六对象）；右键分流 = sendAction 双注册 + NSApp.currentEvent 判型 + menu 生命周期闭环。全仓首个 AppDelegate（@NSApplicationDelegateAdaptor，didFinishLaunching 装配）+ 六控制器单例化（StatusController/OnboardingController/LoginItemController/DisplaySettingsController/StyleController/CpuFanMonitor 同批 static shared，B1-3 NotificationService.shared 先例完成形态；AppConfigStore.shared 随批）+ DaemonInstaller registration/loaded didSet 自转发（接线挂点迁出主窗口内容链——LSUIElement 形态该链永不具象化，真机实证死代码）。
- **图标渲染管道重写：button.image/title 系统管道**——电池位图（isTemplate 走 NSStatusBarButton cell 自适应明暗；低电量红非模板实绘保留）+ 百分比 title + 失联 ⚠ 符号，双源订阅（daemonStatus 1Hz + 百分比显隐）重挂；替代 NSHostingView 子视图形态（两连败实证：variableLength 自适应只询问 button cell → 约束子视图 16pt 视口裁剪图标隐形；SwiftUI 模板渲染跟随 hosting effectiveAppearance 而非状态栏管道恒白 → 浅色外观深色壁纸黑上加黑）。MainWindowView/StatusItemPanelRoot 主题观察内移（App body 不再观察控制器）。
- PowerFlowDiagramNodes batteryPercentText 手拼 `%` → CellarNumericFormat.percent 通路（B7-3 单一出口纪律收口；字面量反钉随批覆盖该文件）。

### Fixed

- **App 静默退出（B8 真机回归，两案同判）**：删除 MenuBarExtra 场景后 SwiftUI 场景账本失锚——AppKit「最后窗口关闭→自动退出」排程检查（`_scheduleCheckForTerminateAfterLastWindowClosed`）判「无窗口无可见场景」（NSStatusItem 对 SwiftUI 场景记账不可见）→ terminate 干净退出、无崩溃报告：安装授权弹窗抢焦点关闭面板后 3ms 一案、面板关闭后 83s 排程延迟一案。死亡相机装具（applicationShouldTerminate 全栈留痕 + 信号/atexit 三路）一次复现定案；0.19.11「无场景即退出」同机制家族。修法 = `applicationShouldTerminateAfterLastWindowClosed` 恒 false（菜单栏应用标准消防出口——只关「关窗自动退出」路，显式退出不受影响）。真机三路验证：面板开关 + 150s 静置存活 / BTM 审批注册翻转存活 / 卸载全链路（死亡序列完整重放）存活。
- **右键快捷菜单收起后残留左键误弹面板**：menuDidClose 复位 `statusItem.menu = nil` 后 performClick 返回路径上残留的 leftMouseUp 会再触发一次分流（左键分支 togglePopover）→ 面板意外弹开。修法 = 0.35s 残留左键吞除窗（真机实证）。
- **图标空壳回归（wire 锚点死代码）**：B8 初版接线挂主窗口内容链 onAppear——LSUIElement 形态主窗口永不打开 = 内容闭包永不具象化，真机实证图标空壳 0×33、触发日志零命中。修法 = 六控制器单例化 + didSet 自转发（@Published 赋值必经路径零时序依赖）+ didFinishLaunching 逐一点火（见 Changed 单例化条）。

## [0.23.15-alpha]

> 背景：修复路标 B7「打磨无障碍批」——深审修复路标最后一批。方案经 plan-reviewer 两轮审核至 PASS（第一轮 1×P1+2×P2+3×P3：横幅字色本地常量违反 CellarUI G2 单落点成文纪律、startAt 增强断言方向与源码实际顺序相反、degraded 横幅无 tint 背景；第二轮 4×P3 全折入）；code-reviewer 落地前全审 **APPROVE WITH NITS**（P0–P2 零，4×P3 登记型，其中 2 条随批收口）；对比度 20+ 比值经两轮独立重算零误差。959 场景全绿（942→959，+17：钉扎-19/a11y-1..6/对比度-1..6/字面量-1..4）；l10n 477→479 双语同步（+2 key）；coverage 92.01%；全量重编译零警告（两处登记警告清零）。**golden 基线预期漂移批**：失败集合 384→390，新增 6 条全部归因 GaugeHero tertiaryText 消费点（对比度修复的渲染面），零不可归因项——发版后走 CI `snapshot-regen` 权威流程重定基线。**daemon 逻辑变更（钉扎行落盘）——升级需重装守护进程**；wire 零 schema 变化。

### Added

- **无障碍（B7-1）**：日程删除图标钮 accessibilityLabel（新 key）；九处滑杆（充电上限/引导/风扇四根/热两根/日程编辑器）与两处 Stepper 标签关联既有 l10n 词；统计范围 chip / 星期 chip / 主窗导航三处选中态 `.isSelected` trait；四张统计曲线卡 accessibilityElement 聚合 + 最新采样摘要值（此前读屏用户拿不到任何图表数据）。
- **对比度场景域**：WCAG 相对亮度/比值/alpha 复合公式进 CellarCoreCheck 纯函数，钉表全组合 ≥4.5:1 断言 + hex 防漂移 + 横幅双口径（vs tint / vs panel 名义实色）。
- **README FAQ**：「更新 App」节增补 Sparkle 更新失败排查（本机代理到 GitHub 间歇 504 → 切换网络节点重试 / GitHub Releases 手动下载 dmg + SHA-256 校验）。

### Changed

- **对比度修复（B7-2，WCAG AA 文本 ≥4.5:1，色相保持最小亮度调整）**：tertiaryText 四主题实色化（旧值 2.15\~3.23:1 全不达标 → #635849/#998770/#5F6972/#88949B，新值 4.95\~6.83:1 且保持弱于 secondary 的层级）；native 主题 tertiary 去二次透明；amberLight secondaryText #8A7A66→#5C5144（4.09→7.61:1）；两条浅色警示横幅字色（Sub80StatusView degraded/hysteresis，2.57\~3.50:1 → #69451E/#7B4C1D 达标；暗主题维持原 warning 色）。视觉身份仅亮度面调整——真机四主题走查见发布说明。
- **数字格式统一（B7-3）**：手拼 `%` 与硬编码单位（A/V/°C/W/rpm）收敛到 NumberFormatter + 单位 key 通路（`dashboard.unit.*` 先例，新 `CellarNumericFormat` 缓存）；`LocalizedStringKey` 插值绕过 l10n 门面的五处改显式通路；`°C` 空格两形态统一带空格；`"--"` 占位统一 `common.nodata`（—）。
- **钉扎状态可检索（B7-4）**：客户端身份锚点解析三分支结果同步写入 daemon.log 文件通道（此前走 os_log info 级不落盘、grep 不可达——0.23.13/14 钉扎状态只能行为学判据确认）；os_log 级别升 `.notice`。daemon.log `grep 身份` 可直接查钉扎启用/降级/失败三态。

### Fixed

- **两处登记警告清零（B7-5）**：FullChargeAutoRestoreDomain 校27-5 断言补 `startAt < routeAt` 源码顺序增强（消「未使用」警告且断言强度提升）；Theme.swift resolve 缓存锁行去冗余 `nonisolated(unsafe)`（NSLock let Sendable）。全量重编译零警告。
- README.en.md 安全表述一行同步（0.23.13+ 钉扎形态；B6 评审 P3-3 顺手收口）。

## [0.23.14-alpha]

> 背景：0.23.13 真机回归热修（R3 风险显形）——0.23.13 启用的 App hardened runtime 在真机上导致 App 双击秒死：dyld 加载期库验证拒绝「ad-hoc 主程序（TeamIdentifier 空）+ SPM 引入的 Sparkle.framework（Sparkle 官方签名，不同 Team ID）」组合（崩溃报告 DYLD `"Library not loaded: ...Sparkle... different Team IDs"` + SIGABRT，四次启动四份崩溃报告实证）。方案 R3 的既定回滚路径执行：**回退 pbxproj 两行**（单开关独立可回滚）；钉扎-18 场景反转为**缺席断言**（防在嵌入 Sparkle 签名链修复前无意再引入同一发版杀手）。**发版前本机构建产物启动实证存活**（B3 教训强化：行为面改动必须真机运行验证——本例静态门禁/签名校验全绿仍拦不住 dyld 加载期失败，已升级为发版硬门）。942 场景全绿（钉扎-18 改断言不改数）；daemon 本体逻辑零变化，但 ≤0.23.12 升级路径仍随本次重装首次落地 B5/B6 daemon 变更 → **升级需重装守护进程**；wire 零 schema 变化；门禁独立重跑全过（942 全绿 / golden 384=384 / coverage / xcodebuild / 启动实证）。

### Fixed

- **App 无法启动（0.23.13 回归）**：移除 `ENABLE_HARDENED_RUNTIME = YES`（Debug/Release 两处）——ad-hoc 签名 + hardened 的库验证与嵌入式 Sparkle 框架签名 Team ID 不匹配，dyld 拒载主框架。B6 的 daemon 侧身份钉扎**不受影响**（hardened 仅是注入防御的补充层；SECURITY.md 已把「同用户进程可向运行中 App 注入」并入定向攻击残留局限，再引入前置 = Sparkle 签名链归一重签，登记为后续项）。

## [0.23.13-alpha]

> 背景：修复路标 B6「XPC 客户端身份钉扎批」——深审 2026-11-07 P2 收口（安全侧最后一项大投入）：变更命令鉴权门从「euid==0 ∨ admin 组成员」升级为「euid==0 ∨（admin 组 ∧ **代码身份钉扎命中**）」。App-route 部署下，同一 admin 用户的任意其他进程（会话内恶意软件）不再能对守护进程下发放电/风扇/校准指令。方案经 plan-reviewer **四轮**审核至 PASS（三轮累计拦下 12+3 项：两连 SPI 事实纠错——连接级/字典级 audit-token API 皆私有，取证原语换消息绑定公开 API `SecCodeCreateWithXPCMessage`；测试诱饵归因错位补 .app 收尾守卫独立覆盖；跨提交场景错位）；code-reviewer 落地前全审 **APPROVE WITH NITS**（P0–P2 零，4×P3 登记性观察；对抗推演 + macOS 27.2 SDK 头文件独立复核）；ds-worker 实施期两次按纪律停下上报，主代理裁决两处落地偏差（偏差一：提取常量改公开 `kSecCodeInfoMainExecutable`——原方案钉的 `kSecCodeInfoPath` 系私有常量且对 bundle 返回 bundle 路径会恒 deny 误杀 App；偏差二：recordRejection 助手落 XPCServer.swift 文件内——Swift private 跨文件不可及 + B5 源钉字面量文件级存活依赖）。942 场景全绿（924→942，XPCPinningDomain 新域 18 组）、golden 384=384 零差异、l10n 零变化、coverage 92.01%、App 产物实证 `flags=0x10002(adhoc,runtime)`（hardened 生效，内嵌 daemon `0x2(adhoc)` 照旧）。**daemon + CLI 逻辑变更——升级需重装守护进程**；wire 零 schema 变化。

### Added

- **XPC 客户端身份钉扎（App-route 自锚）**：daemon 启动期从自身可执行路径派生期望 App bundle 锚点（root 进程观测自身路径 = 用户态不可伪造信任锚；双守卫：`/Contents/` 子串存在性 + 前缀末段 `.app` 收尾，语义标记非层数硬编码——0.23.12 教训延续）。非 root 对端的变更命令须通过消息绑定代码身份取证（`SecCodeCreateWithXPCMessage` → 签名有效 + 标识符 + **主可执行路径精确相等承重墙**）叠加既有 admin 门；取证全链 fail-closed（任何 API 失败 → 字段缺席 → 拒绝，绝不静默放行）；专属拒绝消息 + B5-2 拒绝计数链延续。
- **App hardened runtime**（`ENABLE_HARDENED_RUNTIME = YES`）：库验证默认启用，阻断同用户进程向钉扎宿主 App 注入（与钉扎互补成链）。

### Changed

- **CLI-route 诚实降级**：手工路线 daemon 不在任何 .app 内（无可信锚）→ 维持 0.23.12 现状 admin 组门 + 一次性日志登记（降级不弱于基线，不静默）。
- **非 root raw XPC 客户端的变更命令在 App-route 部署下被拒**（CLI 变更命令被客户端 requireRoot 先拦，本变化对 CLI 用户不可见——README 文档化用法全部 `sudo`）。
- **开发拓扑**：开发版 App（DerivedData）+ 已装 App-route daemon 会被拒——先在 App 面板卸载守护进程再 `sudo cellar install`（README 开发者注记）。App bundle 被移动/改名后变更命令拒绝直至重装守护进程（预期 fail-closed）。

### Security

- 残留局限如实登记（SECURITY.md 同步）：App bundle 用户属主（拖拽安装惯例）→ 定向改写 bundle + 重签名的攻击者仍可绕过（属主归一化与 Sparkle 就地更新互斥，登记为后续项）；CLI-route 无钉扎；getStatus 保持未鉴权（既有登记）。

## [0.23.12-alpha]

> 背景：0.23.11 B5-5 仓库根推导真机回归热修——用户 `sudo cellar install` 实证报错路径 `/Cellar/.build/out/.build/release/cellar-daemon` 双层嵌套：0.23.11 的**三级硬编码上溯**对 SwiftPM 新构建布局（`.build/out/Products/<config>/cellar`——Xcode 26 工具链副产物，四层）少算层级 → repoRoot 误判为 `.build/out` 子目录。fail-closed 行为正确（报错拒装未装错东西——防线起作用，仅推导算法错）。924 场景全绿（纵深-10 补新布局回归钉 + 无标记拒绝 + Package.swift 哨兵哨兵化）；**升级仍需重装守护进程**（0.23.11 的 daemon 安装被本 bug 挡下——B5 daemon 变更随本次重装一并落地）；wire 零 schema 变化。

### Fixed

- **手工安装路线源路径推导（B5-5 回归）**：`helperSourceRoot` 三级硬编码上溯改 **walk-up 找 Package.swift 标记**（从可执行所在目录逐级上溯，标记在位即仓库根——语义定义替代层数猜测，对任意布局深度鲁棒；上限 16 级防环）。安全等价论证不变（walk-up 链条沿运行中二进制的真实祖先目录；CLI 层 fileExists + isExecutableFile 双检保留）。

## [0.23.11-alpha]

> 背景：修复路标 B5「安全纵深批」——五处安全面收口；方案经 plan-reviewer **三轮**审核（REVISE→REVISE→PASS：第一轮拦下方案自身在 /Library/Logs/Cellar 引入的 symlink root 写原语与 0640/admin 可读性矛盾，第二轮拦下自举收敛段绕门残留——「删除而非修补」收敛为门后锁内单一路径）；code-reviewer 落地前评审 REVISE（单条 P1：writeDaemonLog 建档竞速洗白窗——照 CLI install P1-1 纪律随批收口 c1cfdba，其余逐面全过含两项落地偏差裁决）；924 场景全绿（912→924，SecurityHardeningDomain 新域 12 组）、golden 384=384 零差异、l10n 477 key 零变化；**daemon + CLI 逻辑变更——升级需重装守护进程**；wire 零 schema 变化。

### Security

- **固定名临时文件 symlink 竞态纵深加固（B5-1，CWE-59/61）**：root 域五 store（action.json/schedule-state/policy/topoff-state/calibration-state）原子写改 O_EXCL 序列（lstat 守卫仅清普通残留 → `O_CREAT|O_EXCL|O_WRONLY` open → FileHandle 写 → chmod 0644 → rename）——预置符号链接恒 EEXIST 拒写（Apple open(2)：dangling symlink 亦然），目录权限防线（verifyRootOwnedDirectory 启动+安装双校验）被后续变更时独立成立；预置 symlink 场景强断言（throw + 目录外哨兵内容未被改写）。
- **XPC 鉴权失败限流全局化（B5-2）**：per-connection 拒绝计数对重连攻击无效——新增进程生存期全局计数 + 达 50 一次性 error 告警（跨连接攻击可见性）；**对外行为零变化**（拒绝回包/cancel 语义照旧，不冻结合法 admin）。
- **getStatus nativeLimit 读盘 TTL 缓存（B5-3）**：sendStatus 每回包读 /Library powerd plist（App 1Hz 轮询 → 1Hz 读盘）→ 5s TTL 缓存（powerd plist 仅系统设置变更时写；读失败 detectorError 三态语义不变照常入缓存）。
- **daemon.log 双路线统一落盘 + 权限收敛（B5-4）**：App BTM 路线 persistLog（stderr）原被 launchd 丢弃（内嵌 plist 无 StandardErrorPath——spawn 失败教训）→ persistLog 双写（stderr 保留 + 自写 `/Library/Logs/Cellar/daemon.log` **root:admin 0640**（daemon 鉴权边界一致——admin 可读排障、非 admin 不可读）+ 8MB 单份 rotate + logLock 串行（watchdog 遗言例外收口）+ 目录防投毒三重判定（既有目录 verifyRootOwnedDirectory / 新建后属主拒洗白 / 门后文件形态 lstat S_IFREG 守卫））；CLI 手工模板删 StandardErrorPath（两路线统一由 daemon 自写，launchd 重定向面永久退出）；CLI 两处「查看 daemon.log」指引变真实。
- **CLI install 源路径去 CWD 化（B5-5，提权面修复）**：`helperSource = ".build/release/cellar-daemon"` / `plistSource = "Tools/com.cellar.daemon.plist"` 原 **CWD 相对解析**——用户在攻击者可控目录执行 `sudo cellar install` 时 root copyItem + chmod 0755 + launchd 执行 = 任意代码提权。修复 = 源路径自 `Bundle.main.executableURL`（+symlink 解析）推导仓库根（推导失败显式拒装禁止 CWD 回退）+ plist 模板内嵌常量（与 Tools 模板剥空白逐字节一致性源钉防漂移）。

### 文档与版本

- 四方版本 0.23.11-alpha（CFBundleVersion 2311）；CellarCoreCheck 912→924（README 双语言同步；SecurityHardeningDomain 新域）；方案 docs/plans/phase8-0.23.11-b5-security.md（本地私有化）。

## [0.23.10-alpha]

> 背景：修复路标 B4「核心逻辑补强批」——两处 daemon 实证缺陷收口：①校准 hold→discharge 推进持续失败时 24h 兜底 deadline 被 advance 判定结构性短路（动作永不终止、30s 重试日志无限刷）；②巡检 selfheal 锁存无条件覆盖既有终态锁存（单槽互踩——fullOnce 窗终态/崩溃恢复终态的 App 通知丢失面）。深审第三条「selfheal 通知振荡」经独立穷举证实在位防护三层齐全（App 同值守卫 / 锁存无自动清除 / P1-4 前缀豁免），**如实降级为观察登记不修**；方案经 plan-reviewer 第一轮 PASS（2×P2 + 4×P3 折入）；code-reviewer 落地前评审 APPROVE WITH NITS（P0–P2 零：计数时序/回写链/清零出口/双路径一致性逐路径核实，2×P3 断言强度随批修）；912 场景全绿（907→912，新增推进失败三态/生命周期钉值/daemon 源钉五组）、golden 384=384 零差异、l10n 477 key 零变化；**daemon 逻辑变更——升级需重装守护进程**；wire 零 schema 变化（lastAction 零新字面量，复用 calibration:timeout）。

### Fixed

- **校准推进失败兜底不可达（B4-1）**：hold→discharge 推进副作用（26 撤停充 / 26+27 CHIE 写回读）持续失败时内存相位恒 hold——每 tick 均被 advance 判定分支短路，`now ≥ deadline` 的 abort(timeout) 永不可达。修复 = 转移层新增 `advanceFailures` 计数（`CalibrationTickInput` 带默认值扩展，轨道内存态照 debounceTicks 判例）+ advance 判定分支内 `≥ advanceFailureLimit(3)` → abort(reason: advanceExhausted, safety: false)——第 4 拍收口（3 次失败尝试后），abort 臂显式映射复用 `calibration:timeout` 字面量（App 侧通知/记录链零改动；deadline 判定保留但如实定位：被 advance 判定结构性遮蔽，计数收口是唯一可达兜底）。计数清零出口统一 `resetDischargeCounters()`（全生命周期共用点）。
- **巡检 selfheal 锁存互踩（B4-2）**：巡检恢复成功臂 `latchTerminalLiteral(selfheal)` 无判空覆盖锁存单槽——fullOnce 窗终态（`fullOnce:done/timeout`）/`cancel(crash-recovery)` 等既有终态的 App 可见性丢失。修复 = 巡检调用点判空（`latchedLiteral == nil` 才落锁存，既有终态优先 + persistLog 可溯源；兜底语义天然低优先级）；`latchTerminalLiteral` 本体与窗清理消费点零触及。

### 文档与版本

- 四方版本 0.23.10-alpha（CFBundleVersion 2310）；CellarCoreCheck 907→912（README 双语言同步）；方案 docs/plans/phase8-0.23.10-b4-core-logic.md（本地私有化）；B4-3 观察登记：真机若再现 selfheal 通知反复，抓 Cellar 进程日志（`log stream --predicate 'processImagePath CONTAINS "Cellar"'`）+ daemon.log 巡检段按证据单开修复。

## [0.23.9-alpha]

> 背景：0.23.8 B3-3 真机回归缺陷修复——面板在 MenuBarExtra `.window` 容器下**塌缩成细条**（ScrollView 不向系统报告内容理想高，MenuBarExtra 开窗按理想尺寸取 → 取到 ScrollView 最小值；B3 方案 R2 预判的容器自适应风险应验，golden/907 静态门禁不覆盖容器行为，真机运行才暴露——流程教训：**App 层 UI 容器改动必须真机运行验证**，已登记）。修复经真机验证（构建产物独立运行，用户确认面板形态恢复）后发版；零 daemon 逻辑改动（升级无需重装守护进程）；wire 零 schema 变化。

### Fixed

- **面板塌缩（0.23.8 回归）**：原 `ScrollView { … }.frame(maxHeight:)` 直挂——ScrollView 的理想高度是自身最小值而非内容高度，MenuBarExtra `.window` 按内容理想尺寸开窗 → 面板塌缩成一条横带、内容不可见（真机截图实证）。修复 = `onGeometryChange` 实测内容自然高（ScrollView 对子视图纵向提议无界 → VStack 报告自然高）+ `@State` 持久 + 显示高 = **min(自然高, 屏幕可用上限)**：首帧未测量不约束高度（自然撑开，0.23.7 形态）；稳态内容矮于上限时 = 自然高（**视觉与 0.23.7 零差异**）；分区全展开超上限时封顶滚动（B3-3 原目标达成——页脚可达）。内容宽恒定 340（Group 级 frame），测量高与视口高解耦无反馈环；背景/网格底纹/边框保持在 ScrollView 外层不随内容滚动。

## [0.23.8-alpha]

> 背景：修复路标 B3「性能批」——统计页 hover 逐帧整页重投影消除（四卡状态下沉）+ CellarTheme 手写 Equatable 与 resolve 词表缓存 + 面板小屏滚动 + NumberFormatter 静态缓存 + R6 日程宿主 busy 门钉注释收口（B2 必办登记）；wire 零 schema 变化（**零 daemon 逻辑改动**——升级 App 无需重装守护进程）；方案经 plan-reviewer 两轮审核（REVISE→修订→PASS：LinearGradient 在当前 SDK 无 Equatable 改手写 ==、Swift 6 模式 static var 须 nonisolated(unsafe)、R6 实为四处门非三处）；code-reviewer 落地前评审 APPROVE WITH NITS（P0–P2 零：== 18 字段逐一核对无遗漏、锁纪律无持锁跨 await、投影空白归一后逐字相同、golden 384=384 经独立基线重建证实）；907 场景全绿、golden 失败集合 384=384 逐条零差异、l10n 477 key 零变化、coverage 92.11%、CellarApp BUILD SUCCEEDED。

### Changed

- **统计页四曲线卡 hover 状态下沉**（本批最高确定性收益）：原四 hover 态停留页级 `@State`——鼠标 hover 一次触发整页 body 重求值 + 五卡 O(n) 投影（电量分段/连续 run 分组等 ≤720 点 × 多投影）全量重算，拖动 60Hz 每帧如此；下沉为四卡 struct（StatsBatteryCard / StatsTemperatureCard / StatsPowerCard / StatsCapacityCard）后 hover 一次仅重求值单卡。投影随卡迁移；页级 `panel` 容器退役为 fileprivate `statsPanel` helper（DashboardView / AutomationPageView / CalibrationPageView 三处独立实现零触及）；**容量卡 hover 恒带日期逐字节保真**（B2「不改+不该改」裁决随迁为卡内钉注释）。行为登记：数据空↔非空分支翻转时卡级 hover 随卡重置（无害——手势 `.ended` 本就清游标，原页级存续反而渲染过期游标）。
- **CellarTheme 手写 Equatable（排除 accentGradient）+ resolve 进程级缓存**：成员合成被 `LinearGradient` 阻断（当前 SDK 不遵循 Equatable）→ 18 个可比较字段手写 `==`、accentGradient 排除比较（其值由 (style, scheme) 唯一决定——「经 resolve 构造」域内语义自洽，边界钉注释）；resolve 缓存键 (style, scheme) ≤6 条目，消除每次 ThemeProvider body 求值的 25 词条 × CellarL10n.s 词表重建（面板 + 主窗双宿主）；Swift 6 语言模式下 `nonisolated(unsafe)` + NSLock（cellar-daemon 先例）。行为登记：词表缺失回退的 error 日志从每次求值一次降为每 key 每进程一次（缓存固有副作用，噪音减少）。
- **面板小屏滚动**：regularPanel 包 `ScrollView(.vertical)` + `frame(maxHeight:)`（NSScreen.visibleFrame.height − 24，兜底 640、下限 360）——小屏或分区全展开时页脚（含退出入口）不再不可达；内容矮于上限时视觉零变化（maxHeight 是上限非地板）；自绘背景/边框移至 ScrollView 外层（网格底纹不随内容滚动，滚动中唯一可见差异）。
- **NumberFormatter 静态缓存**：`grouped()` 原每次调用新建 formatter（电池规格卡两消费点 1Hz 重渲染）→ `@MainActor static let` 缓存（全库唯一实例化点）。
- **R6 四门钉注释**（B2 必办登记收口）：runControl 单槽队列补发期间，日程宿主 busy 门结构性关闭「过期 config 快照重放复活窗」——列表三处（总开关 / 行内删除 / 添加）+ 编辑器取消/保存（列表行 onTapGesture 不受 busy 门控，busy 期编辑器仍可展开，编辑器两钮是编辑路径唯一防线）各落防误删钉注释；第五门（B2-2 删除确认钮）随发版 commit 并入 R6 库存登记（code-reviewer P3-2，fb7cdf6 发版顺带修正先例）。

### 文档与版本

- 四方版本 0.23.8-alpha（CFBundleVersion 2308）；方案 docs/plans/phase8-0.23.8-b3-performance.md（本地私有化）；code-reviewer P3 登记：手写 `==` 暂无可执行断言（与仓库无 CellarUI 测试栈约定一致，若未来引入 CellarUI 场景检查，「同 key 相等 / 异 scheme amber 不等 / native 深浅相等」为首批场景）。

## [0.23.7-alpha]

> 背景：修复路标 B2「UX 反馈闭环批」——两处破坏性操作确认 + runControl busy 期提交排队 + staleDaemon 文案指位修正 + 数字显示一致性 + 横幅挂点扩挂与位置统一；wire 零 schema 变化（**零 daemon 改动**——0.23.6 用户升级 App 无需重装守护进程）；方案经 plan-reviewer 两轮审核（REVISE→修订→PASS）；code-reviewer 落地前评审 APPROVE WITH NITS（P0–P2 零：队列无卡死/丢笔形态、pendingDelete 无滞留遗漏、13 入口无旁路三问均获代码级推演证实）；907 场景全绿、golden 384=384 逐条零差异、l10n 477 key 全查过、coverage 92.11%、CellarApp BUILD SUCCEEDED。

### Fixed

- **「卸载守护进程」单步破坏性操作**：enabled 态主按钮改两步确认（内嵌确认块照放电先例——警告行 + 确认/返回双钮；pending 残留移除出口保持直呼——故障态恢复出口不加摩擦，设计决策钉注释）。
- **充电日程条目删除单步操作**：宿主层拦截（pendingDeleteEntry 暂存 + 确认块；组件零触及保 golden 零漂移）；编辑态变更四处同步清暂存；被删条目正被编辑的既有互斥保持生效。
- **runControl busy 期并发提交静默丢弃**：单槽排队（latest-wins，fan `fanQueuedApply` 先例镜像）——13 入口（限充/总开关/充满一次/放电/校准/热暂停/日程/迟滞开关/恢复限充）busy 飞行期提交回包后自动补发；**先清槽再补发**（fan P0 卡死教训钉注释）；头注释「非静默」失实修正；行为登记：补发清前笔失败横幅（用户看到最新一笔反馈，与 fan 先例语义全等）。
- **staleDaemon 横幅文案指向已迁走的面板按钮**：改指主窗口「通用」页（六消费宿主统一成立——AlertBanner 四宿主 + LED 轻路径 + 本批新增两页）。
- **数字显示不一致**：dashboard 功率卡近零读数从无符号 `0.0` 统一为 ±0.0 随向（`%+.1f` 单一路径）；统计页功耗卡 24h 窗 hover 时间改时:分（**容量卡恒带日期为正确行为**——多天跨度概览查询，显式登记防后人误判同病）。

### Changed

- **横幅挂点扩挂 + 位置统一**：校准页/自动化页各挂 AlertBanner（B1 登记 P2 收口）；四主窗页统一「页题 → 横幅 → 内容」（B1 评审 P3 收口）；控制失败反馈全 App 六宿主闭环。
- **l10n**：+4 key（`panel.daemon.uninstallWarning` / `chargeSchedule.deleteConfirm` / `common.confirm` / `common.back`）、−1 死键（`panel.action.dischargeToLimit` 零消费清理），474→477 key（README 双语言同步）；xcstrings 保序邻位插入（全排序会产生 2989 行无关 churn——`Tools/merge-*.py` 惯例有同样风险，登记）。

### 文档与版本

- 四方版本 0.23.7-alpha（CFBundleVersion 2307）；方案 docs/plans/phase8-0.23.7-b2-ux-feedback.md（本地私有化）；GeneralSections 挂点注释随 B2-4 统一文案过期，随发版 commit 顺手修正（fb7cdf6 先例）；R6 日程宿主 busy 门不变量与 R5 有界环已在代码注释/commit message 落钉。

## [0.23.6-alpha]

> 背景：2026-11-07 全维度深审（0 P0 / 3 P1 / ~10 P2）B1 收口批——收口三条 P1（27 校准终态漏记 / 主窗控制失败反馈无渲染面 / App.init 回调接线时序依赖）+ SECURITY.md 写面三处改如实 + 文档数字漂移修正；wire 零 schema 变化（lastCal 三键既有可选字段恒填，无新键无新字面量）；方案经 plan-reviewer PASS 评审（P2/P3 意见折入）；code-reviewer 落地前评审 APPROVE（P0–P2 零：③b 26 不可达双门证明、单例迁移无静默失效形态）；907 场景全绿、golden 失败集合 384=384 逐条零差异、CellarApp BUILD SUCCEEDED、coverage 92.11%。

### Fixed

- **macOS 27 校准自然终态（done/timeout/safety）永不写入「上次校准」**：27 观测段补校准终态观察空闲臂 ③b（26 执法段空闲臂的观测段对偶——根因：空闲臂挂在 `performTickLocked` 的 backend guard 之后，27 平台 backend 恒 nil 全部 tick 走观测段早退致其永不可达）；判定经新纯函数 `calibrationIdleOutcomeObservation` 单一谓词源（两臂共用防判定漂移）；锁存为全部终态路径汇合点（`terminateCalibration` / `terminateMonitoringLoss` 均写 `latchedLiteral`），`startedAt` 去重防锁存存活期重写；26 行为零变化（③b 经 `modernBackendTerminalLocked` 双门确认不可达，两臂每 tick 互斥无双记录）。
- **主窗口控制失败反馈无渲染面**：`ControlPageView` / `GeneralSections` 各挂一处 `AlertBanner`（与面板同源反馈——`runControl` 失败 / daemon 拒绝 / statusFailure / XPC 失联在主窗两控制宿主页可见可重试，参数与 `PanelView` 逐字同构）；无失败态零渲染零布局占用；文案沿用 `panel.banner.*`（stale 文案分宿主改写归 B2；校准页/自动化页扩挂点登记后续批）。
- **App.init 回调接线时序依赖**：通知四接线整体迁出组合根 `App.init` 进各控制器 init 自标定（`StatusController.init` 三接线 + `OnboardingController.init` 授权请求——幸存实例诞生即自带接线，把 0.4.1 批开始的迁移做完整，时序依赖归零）；`NotificationService` 单例化（`static let shared` + `private init`，迁移前全库唯一构造点实证）；WP5 delegate 早期赋值锚点保留 App.init 首段；outlet 本体保留（解耦与可覆写面不变）；「两处接线」注释计数漂移修正为迁移前实数 4 处。

### Changed

- **实例态 600s 通知冷却表随单例获进程级生存期**（现状 App 结构体重建即重置——附带改进登记非回归；suppression 两个 1h 冷却本为 static 不受影响）。
- **SECURITY.md 写面三处改如实**：SMC 键表补风扇 `F0Md/F0Tg/F1Md/F1Tg` 与 MagSafe LED `ACLC`（条件功能键层，接管开启/用户显式配置时写）；持久化清单补全（5 JSON + `/var/root` defaults 域 + flock 锁 + daemon.log）；getStatus 未鉴权回包范围如实（`scheduleJson` 作息元数据 / lastCal 三键 / thermal policy——超出公开 IOKit 电源信息的行为元数据，无凭据无用户标识，裁剪评估登记后续项）。
- **文档数字漂移修正**：doctor 十九项（`DoctorCommand` 注释「十八项」过期）、l10n 474 key（README 双语言「472」过期）、CI golden 计数注释 426 张（「84 张」「156」过期）、覆盖率 92.11%（README「91.97%」过期）。

### 文档与版本

- 四方版本 0.23.6-alpha（CFBundleVersion 2306）；方案 docs/plans/phase8-0.23.6-b1-p1-closure.md（本地私有化）；CellarCoreCheck 904→907 场景全绿（+3 钉面：校准-37 空闲臂双挡门 / 校准-38 五终态字面量全映射 / 校准-39 非校准字面量 nil）。

## [0.23.5-alpha]

> 背景：真机实证（2026-10-13/14）——macOS 27 机型 CHIE 残留巡检命中的 `dischargeToLimit:safety` 一次性字面量被观测路由臂直写进 `lastStatus`，而 27 早退通道（后端永久缺席分支）尾部无每拍重构，透传把字面量冻结为「永久最近动作」；用户动作 `clearUserActionLatch` 因字面量未进锁存器而空操作 →「放电已安全终止，已恢复充电」红色横幅永久驻留且不可清除。三件套（P1 通道 + P2 语义分级 + P3 生命周期）同版发布、分 commit 落地；wire 零 schema 变化（lastAction 新字面量 = 上报值变化非键变化）；方案经 plan-reviewer 两轮评审（REVISE→PASS）；golden 失败集合改前/改后 384=384 逐条零差异。

### Fixed

- **27 通道「放电已安全终止，已恢复充电」横幅永久驻留**：巡检命中不再直写 `lastStatus`（观测路由臂 `_ =` 消费）；27 观测段 lastAction 改每拍重构（`sampleAndPublishLocked` → `effectiveLastAction(nil)`）拆掉透传冻结土壤——存量冻结值升级首拍自动清除（**升级即自愈**）；用户动作清除契约恢复（锁存经 `buildStatusLocked` 锁存生效值消费，26/27 行为一致）。
- **巡检命中可溯源**：`patrolCHIEResidualLocked` persistLog 双臂落盘（0.20.1 P0 纪律——命中原只进内存事件环，daemon.log 零痕迹不可事后排查）。

### Changed

- **巡检自愈语义分级（事件与状态分流）**：巡检恢复成功产 `dischargeToLimit:selfheal` 新字面量（终态锁存通道），**不入失败横幅**——macOS 通知一次性知情（新事件 `residualSelfHealed`，epoch identifier 豁免冷却）+ 面板绿色轻提示 5s 自动消退；恢复失败臂返回 nil 不产字面量不锁存（实况未恢复不得告「已愈」——persistLog error + 下拍巡检重试 + 自愈计数链承接）；`dischargeToLimit:safety` 保留给真动作安全终止（温度/地板/监护缺失）。
- **26 行为登记**：巡检命中呈现从 ≤30s 自清变为锁存驻留至用户动作（P0-2「下一次用户动作自然清除」契约文字级对齐，绿色轻提示感知差异小）；后端重建瞬态窗内 lastAction 从透传变锁存??nil（陈旧横幅提前消失，方向良性）；恢复失败臂返回 nil 后同拍照常 enforce（写 CHTE/CH0B 键族不触碰 CHIE，无乒乓面）。

### 文档与版本

- 四方版本 0.23.5-alpha（CFBundleVersion 2305）；方案文档 docs/plans/phase7-0.23.5-patrol-banner-lifecycle.md（本地私有化）；CellarCoreCheck 断言 2136→2146（+10 钉面：selfheal 字面量契约/通知映射族五钉/横幅-6 语义分级主钉 + 空串回归钉/用例100·101 锁存与清除两钉），904 场景全绿。

## [0.23.4-alpha]

> 背景：统计页「最大容量趋势」卡横轴标签重叠走查实证（2026-10-09）——UI 修复顺手批 + Sparkle 自动更新链首次实战载体（本机 0.23.3 将于发布后 ≤24h 自动发现本版）。wire 零 schema 变化；golden 零变更。

### Fixed

- **统计页最大容量趋势卡横轴标签随数据积累重叠成糊**：35 天保留窗 × 固定 1 天步长（0.18.1 T6 写死），33 个日标签全数挤入绘图区——Charts 对显式 stride 自定义轴标签不做空间取舍（0.18.1「自动取舍」假设被实测证伪）。X 轴步长改随数据跨度分档（≤12 天 = 1 天 / 13-24 天 = 2 天 / ≥25 天 = 5 天——CellarCore 新增 `ChartAxisStride.capacity` 纯函数），标签数钉 ≤14（绘图区容量 ~15 内）；显式 stride 机制保持（不用 `.automatic`——0.18 短域 label 消失教训，翻案需重新实证）。
- **容量卡副标题补「恒显全保留窗」时间口径**：容量是慢变量、恒走全保留窗概览查询与所选范围无关（既有设计显性化，语义不动）。

### 文档与版本

- 四方版本 0.23.4-alpha（CFBundleVersion 2304）；测试统计39（ChartAxisStride 分档九向量：三档内值 / 档界 / 防御端点）。

## [0.23.3-alpha]

> 背景：0.23.0 自研更新检查器（URL 白名单 + SHA-256 手动核对）升级为 Sparkle 2 的 EdDSA 验签通道（项目**首个第三方运行时依赖**——MIT）；四轨评审通过（常规三轮 REVISE→PASS + 红队两轮「方案完备」——终签轮抓出回读门必要性与 appcast 三处文本级漏网）。903 场景（894 − AppVersionDomain 退役 + 守卫/回读保活新增）；golden 零漂移；wire 零 schema 变化。

### Added

- **应用内更新（Sparkle 2，0.23.3 首装 / 0.23.4 起闭环）**：每日至多一次 appcast 只读检查 + 关于页「检查更新」手动触发；发现新版弹 Sparkle 标准更新窗（安装 / 跳过此版本 / 稍后提醒——提示可关闭三态），**点「安装更新」才开始下载**；更新包经 **EdDSA 签名验证**（公钥钉 App 内 / 私钥仅发布机钥匙串）验证不过拒绝安装；无遥测（`SUSendSystemProfile=false`）。首版自举：0.23.3 本身无前版消费方，自动更新提示从 0.23.4 发布起生效。
- **发布链机制化（防静默停更三断言）**：打包脚本头部 tag 精确匹配断言（`--tags` 匹配 lightweight tag——忘 bump VERSION 必红）；appcast 生成步（sign_update 签 zip → edSignature/length 双验 → 字段四件套自检 xmllint+grep）；发布后 `curl -sIL` 断言 200 + enclosure sparkle:version 核对（发布纪律见 SMC-NOTES §11.18）。
- **suppression 恢复臂×校准守卫**（0.23.2 深查窄竞态闭合）：校准动作在轨期间 App 侧恢复臂静默（`calibrationActive` 门——此前冻结锁存会驱动恢复臂每 10 min 写 MCL=80 压住充满相）；daemon 侧 chargeFull stay 拍增**域读回保活**（回读门——读实际态失配才重写 {100,1}，非簿记门：在途 API 写不回填簿记、簿记门恒假不闭合——坏序论证入代码注释），顺带覆盖校准期间一切外部覆写含机制关闭自愈重开。

### Removed

- 自研更新面退役（0.23.0 完成 Oasis 使命）：`UpdateChecker` / `AppVersion` / about.update.* 六键 / 应用内自研呈现行——EdDSA 验签为更强原语整体替代 URL 白名单/同版本去重/失败不写戳逻辑（安全资产交接记录见 SMC-NOTES §11.18）。

### Changed

- 依赖声明：README「零第三方依赖」表述退役——Sparkle 2（MIT）为首个运行时依赖（EdDSA 验签 + 成熟安装器 + 本地钥匙串签名，无 CI secret）；SECURITY.md 网络面改写（每日 appcast GET ≠ 自动下载；EdDSA 仅覆盖 zip 自动通道，dmg 手动路径靠 GitHub TLS + SHA-256）；Sparkle 钉 2.10.0（Package.resolved originHash 随批入库）。

## [0.23.2-alpha]

> 背景：fullOnce 27 窗模式（0.23.1 置窗-only 化）恢复恒需手动点击——用户不在场即整夜 100% 满充；校准自 0.20 M1a 起 27 结构性不可达（maintain/advance 的 backend 非可选 + 调度臂/守卫三面封死），与 fullOnce 27 原生守卫绕过自相矛盾。本批在同一套窗/域/适配器机制上补齐两个缺口（双轨终判：常规 PASS + 红队「方案完备」，§1 裁决九条全落字）。wire 零 schema 变化（能力串追加为上报值变化非键变化）；App 零 UI 改动（校准按钮与调度卡经能力门数据驱动放行）。

### Added

- **fullOnce 窗自动恢复（27）**：充满判定复用 `OneShot.isFullOnceComplete` 单一真相 + 窗模式专用 3 拍去抖（新 `FullChargeDetection`——26 动作轨 2 拍独立演化）；挂点钉 `observationTickLocked` 头部（日程转移后、topoff 路由前），充到 100 后 ~1.5min 自动回落（域写交同拍汇聚路由收敛——**自动路径零 tick 零域写防嵌套 tick**）、4h 超时兜底（`fullOnceWindowTimeout` 别名同源 `OneShot.fullOnceTimeout`）；共用清窗 helper `clearFullOnceWindowStateLocked`（窗标志 + startedAt + 计数器 + **calibrationCoexistenceState**〔兼修 0.23.1 手动恢复 suspected 吞写潜伏缺陷〕+ 字面量锁存——`.full`→`fullOnce:done`/`.timeout`→`fullOnce:timeout` 复用既有映射零新增；手动五点恢复/setLimits/disable/SIGHUP/cancelAction 全部收口走 helper，计数器复位另钉「窗口非活跃拍」单一谓词点）。
- **校准 27 适配（手动 + 自动调度全量）**：能力解禁（`noBackendTerminalDisposition` CHIE 可写臂追加 `calibration`——无 CHIE 臂/26 清单不变）；`observationRoute` 增 `.maintainCalibration`（照 `.maintainDischarge` 豁免/止损同构）；27 调度臂（observationTick 内 `calibrationAutoStartReady` → `startCalibrationLocked(.auto)`，拒因照 26：persistenceFailed warn/其余 info 顺延）；`startCalibrationLocked` 平台判别绕过原生守卫（M1 同论证——域写 100 覆写 MCL；**26 守卫逐值不变**）+ 27 启动序列进相域直写 100（经 `topoffExecuteWriteLocked` 簿记包装回填 lastWrittenLimit 消 10min 盲窗；写失败 6h 相位超时兜底）；`maintainCalibrationLocked`/`advanceCalibrationLocked` 双参数化（`backend`/`client` 双可选，**26 分支逐行原样**）——27：chargeFull/hold 零写浮充、advance 撤停充跳过 + CHIE 经 `DischargeAdapterControl`（失败相位不推进下拍幂等重试）、restore/abort 域直写 target；完成判定复用 `calibrationTick` 既有轨道（不另立计数器）。
- **互斥双向拒因**：fullOnce 在轨 ∧ 27 → `.actionOccupiedOn27`（幂等拆分——26 静默幂等返回不动）；校准启动 ∧ 窗活跃 → `.fullOnceActive`。两拒因 message 硬编码先例文案（XPC errorReply 上屏）。

### Changed

- **doctor 检查 15 翻新**：27 注释理由改写（校准冲突 FAIL 分支不可达的现理由 = 27 残留非物理执法，非已失效的「编排终态拒绝」）；非 sub80-active 臂文案「执法由编排接管」→「执法由 Cellar 域承载通道接管」。
- **`topoffExecuteWriteLocked` 放宽 internal**：校准启动/恢复/中止臂复用域写簿记包装（persistPolicyLocked 放宽先例；executable 模块外不可达，单一属主不变量不破）。

### 文档与版本

- 四方版本 0.23.2-alpha（CFBundleVersion 2320）；FAQ（Q7 校准 27 首次可用扩写——hold 浮充差异/守卫绕过说明/**过夜行为「早晨电量可能低至 10%」如实声明** + 新 Q22 充满一次自动恢复含 degraded 通道回落 ~1h 注记）；README zh/en 场景数（894）；SMC-NOTES §11.17。

### 固定不变（本批红线核对）

- **26 红线**：全部新行为挂平台门后（`modernBackendTerminalLocked`/能力臂）；26 动作轨完成/超时恢复链、原生守卫逐值、校准执法段维护分支逐行原样；`observationRoute` 既有六行真值表零回归（缺省参兼容）。
- **golden 426 张零漂移**（本机失败集与 HEAD 基线 diff 实证零差异）；wire 零 schema 变化；l10n 零变化。
- **既有测试 875 全数零回归**；场景 875 → 894（+19：检测-1..6 / 窗钉-1..4 / 校27-1..8 / 校准-34a）。

## [0.23.1-alpha]

> 背景：0.19.20 编排链退役后架构收敛「daemon 域承载」单通道（模型 v2 实证——域写值直接流入 MCL 执法，App set 断言链无职责）。本批为年度最大删除手术：**编排退役 ≠ 整文件删除**——待删面里的 27 执法引擎（观测 tick）、26 红线平台门、恢复臂与 wire 兼容面为幸存者，全部函数级拆解处理（双轨三轮评审终版：常规 PASS + 红队「退役面完备」，§0 裁决十条全落字）。wire 零 schema 变化（orchestration 载荷照填 enabled=false、`capabilityOrchestration` 照报作 27 平台判别标记、setOrchestration/reportOrchestration 命令族保留、两窗字段沿更名门恒填）。

### Removed

- **编排链全链退役（daemon 域承载单通道收敛）**：`NativeOrchestration.swift` 整删（nativeTarget/assertionRequest 决策族/OrchestrationState 五字段；wire 三类型先迁 `DaemonXPC.swift`）；`Topoff.convergenceRoute` desired 推导链删除（域承载全区间即新常态——domainBackstop 的编排开关前置项显式删）；daemon 观测 tick ③断言签发臂删（①日程转移 + ②汇聚点路由消费迁移为独立 `observationTickLocked`，挂点保留）；`discardStaleOrchestrationPendingLocked` 删；fullOnce 27 分支/cancelAction 27 臂置窗-清窗-only 化（pending 产出臂删）；`restoreChargeLimit` 重写（清窗 + 清锁存 + 即时 tick 域写 target——pending 产出与编排开关前置拒收删）。
- **App 侧编排执行链八项删**：consumeOrchestrationPending / orchestrationTask / processedOrchestrationTokens / 编排状态·开关·生效中三计算属性 / setOrchestration 发送端 / ingest pending 消费挂点 / ControlAttempt.setOrchestration / embeddedExecutorAvailable（唯一消费面 = 编排节）；`OrchestrationSectionView` 整删 + 通用页编排节删 + 面板/自动化页「原生最低 80」标注删（<80 全区间域承载后失实——R4/常规 P1-6）。
- **doctor 检查 19 退役**：fullOnce 临时放开残留检测删除（新常态下 MCL 读回 100 即域承载稳态，触发面 = 常态必误报）；连带 `NativeLimitSet.fullOnceRestoreAvailable` 退役（唯一双消费面随批消失）；检查 19 位号留空（编号空洞如实登记，17/18/20 位次不重排）。
- **测试/golden/l10n 清账**：OrchestrationDomain 整域删除（78 check——F-1 透传钉迁政策镜像面、wire 编解码往返钉迁 NativeLimitWireDomain）；Topoff/TopoffReadback/CHHysteresis/CalibrationCoexistence/DischargeOscillation/NativeLimitSet 六域 desired/开关参断言翻新；新增 OrchestrationRetirementDomain 结构钉面（冻结偏好零消费断言/observationTick 迁移钉/置窗-清窗-only 化钉/恢复臂重写钉 + Schedule 断电簿记臂保留钉/wire 恒填钉）；892 → 875 场景；Orchestration_* golden 5 组 30 张删（456 → 426）；l10n 死键 26 删（settings.orchestration._/settings.execution._/fallback 四键/schedule.nativeFloor）。

### Changed

- **26 红线平台门更名（行为零变化）**：daemon `orchestrationTerminalLocked` → `modernBackendTerminalLocked`（6 消费点：观测 tick 挂点/observationRoute 入参/Schedule:101 断电簿记臂〔R1 保留仅更名+注释翻新〕/wire 两窗三键恒填门等）；App `orchestrationTerminal` → `platformModern`（6 消费点：W4 对账门/MCL 采样门/fullOnce 按钮二态/temporaryFullOpenActive/nativeLimitFullOnceHintWord）；`Discharge.observationRoute` 入参同步更名。`capabilityOrchestration` 能力串照报——旧 App 与全部消费点依赖它作平台标记。
- **fullOnce 纯 daemon 化（R4）**：27 前置收敛平台判别 + 原生守卫绕过（`.orchestrationSwitchOff`/`.orchestrationTerminal` 拒因删除）；置窗后即观察 tick 域随写 100（M1 模型 v2——域写值直接执法）；`temporaryFullOpenActive` 判定源改挂 wire `fullOnceWindowActive`（横幅/恢复按钮随 daemon 置窗/清窗轮询自然刷新）；窗毕维持用户显式恢复（无超时无自动——现状 27 语义走查措辞修正）。
- **MCL 对账面收敛**：`shutdownExpectation` 八行表 → **四行表**（两窗/mode 关恒 100 / degraded → max(target,80) / 非 degraded 域承载 → 100——原「编排开 ∧ ≥80 → target」行随编排退役删除）；`compensationSilenced` **宽读钉死**（`sub80State == .active` 即静默全区间含 ≥80——防新 App + 旧 daemon 混装窗 G1 复活，红队 §0.9）。
- **setOrchestrationEnabled 冻结偏好化**：收敛为 policy 照写 + persist + 回读（toggle 清窗臂与即时 tick 删除——命令触发的行为臂随断言链退役，防旧 App 混装窗内切开关无声取消在途 fullOnce 窗）；`reportOrchestration` 收敛 token 幂等日志 no-op；`orchestrationStatusLocked` 改硬编码 false 数据源（冻结偏好镜像——policy 读回路删除）。
- **R10 域生效值失配提示迁家**：原编排节 readbackLine 的「系统设置 X% 已被 Cellar 目标 Y% 覆盖」提示迁通用页守护进程节尾行（新键 `settings.domain.overrideNotice`；数据源 = MCL 读回 30s 采样，面板恢复臂判定源共用）。
- **doctor 检查 17 改文案**：「执行通道：App 内嵌 set 通道（唯一）」→「执行通道（恢复/对账用）」（编排断言面退役后 set 通道剩余职责 = 恢复链 + W4 对账残余车道；探测对象 = MCL set 可用性不变）。

### 文档与版本

- 四方版本 0.23.1-alpha（CFBundleVersion 2310）；FAQ 2 处编排提法改写（Q14 快捷指令退役注记 → 0.23.1 全链退役 + 混装升级纪律；域通道降级措辞去「编排断言同步」）；README zh/en 编排行与快照/l10n 数字（426 golden / 477 key）；SMC-NOTES §11.16（退役清单 + **≥80 守备迁移时延登记**〔行为通道收敛链 ~30 min–1h，周期读回对 MCL-only 漂移无感知的最坏承接链如实入账〕+ **混装死面登记**〔旧 App fullOnce/恢复死面 = 有界退化，FAQ 升级纪律承接；新 App + 旧 daemon 恢复靠域写，前提 = 静默门宽读〕）。

### 固定不变（本批红线核对）

- **wire 零 schema 变化**：orchestration 载荷照填（enabled=false/pending 恒 nil——值语义按冻结窗收敛为预期变化）、`capabilityOrchestration` 照报、两窗字段沿 modernBackendTerminal 门恒填、setOrchestration/reportOrchestration/restoreChargeLimit 命令族与键组保留（旧 App 混装窗可发不报错）；Schedule:101 日程断电簿记臂保留（27 夜窗零回归）；26 平台全部消费点行为零变化。

## [0.23.0-alpha]

> 背景：四层根因链已闭环（模型 v2 定谳：域写值直接流入 MCL 执法），0.21.2 收紧模式实证自动放电在健康态永不触发（目标 70、电量 95+、零触发），Shortcuts 备用通道自 0.21.0 embedded set 主通道化后边际价值归零。本批为年度最大简化批：**退役不再产生价值的自动机与备用通道**，把交互矩阵写者面收敛到最小稳定集——简化不许删出新洞（交互矩阵随审，双轨评审 + 红队 F1-F11 全吸收）。wire 零变化（`autoDischargeEnabled` policy 镜像照填、`autoDischargeSuspended` 恒 false、能力上报不变）。

### Removed

- **自动放电自动机退役（保留手动按钮 + CHIE 迟滞）**：删除 tick 内自动触发链（三门判定/振荡熔断/冷却与重插门/意图降限观察器/strike 边沿锁存簿记）与通用页「自动放电」开关、振荡暂停横幅、面板自动挡状态行、CLI status「自动放电」行。**保留**：手动「放电到上限」全链（deadline 2h / 取消条件 / 合盖安全闸 / 热守卫）、CHIE 迟滞备用通道（opt-in，降级稳态第二生命线）、旧 daemon 混装窗兼容面（`dischargeToLimit:autostart` 字面量解析、`.autoDischargeStarted` 通知事件与 l10n 键——新 daemon 恒不产，随批注记）。**升级后必须重跑管理员安装命令**（`sudo cellar install` / 面板重装）——旧 daemon 的自动放电开关在 0.23.0 App 中已无 UI 关闭入口（混装窗走查纪律同 doctor 三方一致）。
- **Shortcuts 备用通道退役（全链）**：`ShortcutRunner`（ShortcutsRunning/ShortcutProcessRunner/ShortcutLimitExecutor/OrchestrationSettings）与 App 六点接线全删——App 内嵌 set 为唯一执行通道；编排节快捷指令名输入框与三步创建指引删除（不再指引创建无消费者的快捷指令——红队 F2 语义真空修复；MCL 通道缺席机器节级空态，失败细节仍由 lastError 行的 MCLSetFailure 结构化文案承载）；doctor 检查 17 判定收敛（`shortcuts list` 探测退役，文案「App 内嵌 set 通道（唯一）」）；`embeddedExecutorAvailable` 语义收敛 = `readbackAvailable`（26 红线语义核对：orchestrationTerminal 门先行恒 false）。
- **测试/死键清账**：振荡/熔断/触发判定/伴随判定/边沿锁存/意图降限观察场景族删除（振荡-1..9、乒乓-2/3、自动-1..6/12/13/20..34、边沿-4..6、校准-32、set-3..5；921 → 892 场景，删 41 增 12——留自动-7..11/14..19 兼容锚与振荡域乒乓-1/矩阵/wire 面）；l10n 死键 13 个（settings.autoDischarge.* 七键、panel.discharge.autoOn/autoSuspended、panel.sub80.experimental/.desc、settings.orchestration.shortcutName/setup——排除 `notification.autoDischargeStarted` 兼容保留）；Sub80Status_experimental golden 6 张随用例退役（462 → 456 权威待 CI regen 核对）。

### Changed

- **degraded 稳态写值统一**：新增 `Topoff.degradedWriteValue(for:) = max(target, 80)`（与 `SuppressionRecovery.openValue` 公式互钉注释）；四写点联动——convergenceRoute degraded 断言钳、strike 降级拍、healTick 自愈失败回稳态、healTick 无差别超时臂全部改走 helper；W4 期望表行 6/7 同步翻新（编排关 ∧ target 85 ∧ degraded 期望 85 不再钳 80——防 D2×W4 新互搏，场景域四写点同值钉面）。降级横幅参数化（回退值随实际域写值 %lld，数据源 sub80WrittenLimit）+ 标题去「<80」偏概全（「限充执法已降级」——degraded 非 <80 专属，编排关 ≥85 域承载态亦可达）。登记已知项：degraded 稳态写 target 后，target ≥85 的降级执法回带判定随 target 抬升——CHIE 迟滞（target<80 门）不覆盖，自愈探针 ≤1h 为唯一回稳态路径。
- **sub80 <80% 执法摘「实验性」帽**：`Sub80StatusView` experimentalTarget 徽章参数族删除；全库「实验性」措辞清扫（MCLSetFailure.nativeFloorMinimum 文案改「更低目标由 Cellar 限充通道直接执法」；<80 执法自 0.20.0 起生产连日实证，不再以实验性示人）。
- **CHIE 开关措辞通俗化**：「topoff 失效时使用 CHIE 备用通道（实验性，约 1 循环/天）」→「限充通道降级时改用断电保护（备用，约 1 循环/天）」；迟滞执法横幅同步去「实验性/CHIE」措辞（zh/en 双语）。
- **doctor 检查 17 收敛**：快捷指令三分支判定退役（探测子进程 `shortcuts list` 不再执行），MCL 读回单源判定——27 可读 → PASS「App 内嵌 set 通道（唯一）」；不可读 → INFO（域通道承接 + 系统设置退路，无快捷指令指引）；26 → INFO 不适用。

### Added

- **GitHub 更新提示（第一档）**：`AppVersion.isNewer` 纯函数（CellarCore；`vX.Y.Z[-suffix]` 解析、alpha→final 同号提醒、畸形容错恒 false）；`UpdateChecker`（App 层）——启动检查（成功才写 24h 节流戳，失败静默下次重试）+ 关于页手动「检查更新」（绕 24h 不绕同版本去重）+ 关于页新版本行 + 同版本只通知一次的系统通知（不走事件枚举，identifier 版本限定）；**唯一出站网络 = `api.github.com` 只读 GET（10s 超时、无遥测）**，「前往下载」经 URL 白名单（https ∧ github.com，fail-closed）；不自动下载/安装。SECURITY.md/README 网络声明随批改写（原「无网络访问」与本特性冲突——红队 F8）。
- **文档叙事**：FAQ 四问（自动放电退役回落语义 / 系统设置干扰下为何能自愈 / 更新检查网络行为 / 快捷指令退役残留说明）+ 混装窗「升级 App 后必须重跑管理员安装命令」；README zh/en 功能表、验证数字（892 场景 / 456 golden / 502 l10n key）与网络声明；SMC-NOTES §11.15（简化批 rationale + 退役清单 + 矩阵增量）。

### 固定不变（本批红线核对）

- **wire 零变化**：`autoDischargeEnabled` 照填（policy 镜像——旧 App 兼容）、`autoDischargeSuspended` 恒 false（振荡熔断退役）、能力上报不变、XPC auto 键校验保留。
- **手动放电全链不动**：启动前置（mode/外接/电量/合盖闸）、2h deadline、取消条件（extRestored/隐式取消/睡眠/合盖中止）、CHIE 写路径、终态恢复与巡检兜底；`noteDischargeTerminatedLocked` 收缩为 CHIE 迟滞失效钩（五挂点纪律不变）。
- daemon / CLI / App / 发布脚本四方版本 0.23.0-alpha（CFBundleVersion 2300）。

## [0.22.4-alpha]

> 背景：2026-10-04 13:32 真机事件——App 恢复写 80 成功 2 秒后被自家「关断残留补偿臂」打回 100。根因 = 期望表旧模型「域执法需 MCL=100」被证伪：新经验模型（v2）为**域写值直接流入 MCL 执法（含 <80）**，MCL=100 = 无限制且诱发系统 agent 自主再关。本批根治写入者自我打架：补偿臂在域承载态/自愈探针期静默 + setTarget <80→100 映射退役 + 恢复重试解锁（单一冷却口径）+ 对账每跳新鲜 status。交互矩阵全格收敛（双轨评审 + 红队矩阵终签「完备」），daemon 零逻辑改动、wire 零变化、零 UI 改动。

### Fixed

- **补偿臂门控（13:32 互搏根治）**：关断残留对账（W4，30s 循环 + 即时变体）补偿前先过 `NativeLimitSet.compensationSilenced` 静默门——域承载态（sub80 .active ∧ 目标 <80 ∨ 编排关）与自愈探针观察窗不对账（域写值直接执法，补偿写 100 即互搏元凶）；**显式排除**：编排开∧≥80（本区间周期对账防线唯一执行者，红队 F1）、degraded 稳态（写 80 = 域通道死亡最后防线，与 D2 域镜像同值零对抗）、26/off/nil（既有行为，nil 恒不静默——红线）。每跳先经 XPC 直读新鲜 status 再判门（日程窗进出是 daemon 自治转换、缓存 wire ≤60s 陈旧会误判「窗在位」恰发一拍 100；失败跳过本跳不回退缓存）；fresh status 仅用于门与期望判定，不进 ingest（防通知/边沿基线双路径干扰）。
- **setTarget <80→100 映射退役（W1）**：`NativeLimitSet.setTarget` 改 `-> Int?`——≥80 原值、<80 → nil 不写（编排链唯一消费点 `consumeOrchestrationPending` nil → skip 且不回报 reportOrchestration，daemon 侧 TTL/丢弃语义自洽；执行体协议与两实现同步适配，nil 防御分支走抛错不虚报成功）。旧「<80 set 100」基于已证伪模型，恢复臂开启垫脚石后域即时接管。
- **恢复重试解锁（W3 单一口径）**：`SuppressionRecovery.shouldAttempt` 删除 `lastOutcomeSucceeded` 参数——0.22.2「成功后持续锁存不重试」防护的补偿互搏面已随门控消失，重试唯一口径 = 10 min 冷却节奏（锁存释放前稳定重试，13:32 链中「成功后永不再试」恢复停滞翼消除）；边沿臂不再旁路冷却（拍动亚态 b′ 下写节奏 ≥10 min 限速，首包破例保留立即——App 重启无在途风险）；新增 `fullOpenWindow` 输入——fullOnce/日程窗内不派发（窗语义 100，恢复写 80 对抗窗语义）。

### Changed

- daemon / CLI / App / 发布脚本四方版本 0.22.4-alpha（daemon 仅版本串零逻辑改动；wire 字段零变化）。
- doctor 检查 20 失配文案补静默态口径：「域承载态/自愈探针期不对账属预期」（与 App 补偿臂同一纯函数判定单一真相；检查结论与退出码不变）。
- docs：FAQ Q16 模型 v2 口径（域值直接执法、勿设 100% 教育不变）；SMC-NOTES §11.14 登记（模型 v2 全表 M1-M5 + 四层根因链 + M5/b′ 待定谳位）。

## [0.22.3-alpha]

> 背景：2026-10-04 10:19 真机事件——suppression 锁存被单次瞬态一致读回虚假释放（恰逢 daemon 自身 10 min 限频重写留下的窗口，agent 再关有延迟），释放后无任何周期读回（读回只挂「违规拍 ∨ 锁存期」，非充电死寂态两者皆空），机制关闭不可见 → 电池 94→100 自由充满。本批根治两处结构性缺陷：**释放判据加持续性**、**owned 拍周期域读回补盲**，保证 0.22.2 已就位的恢复链（写开启值）永远看得见目标（任何静默漂移 ≤10.5 min 被重新捕获）。

### Fixed

- **锁存释放判据持续性**：锁存解除从「单次一致读回即清零」改为**连续 2 次一致读回 ∧ 过 120s 瞬态守卫**（守卫 = `now − lastWriteAt ≥ 120s`，结构性排除「读到自己的重写」瞬态窗形态；守卫窗内一致读回不计不减）——单次一致不再释放，签名命中即打断 streak。真健康释放延迟 ~3 min（横幅多挂两三分钟，无功能影响）。同一判据经 `healTick` 注入参同步覆盖降级态（降级态锁存释放同判据、签名簿记同源）。
- **owned 拍周期域读回（读回盲区根治）**：daemon 预检从两臂扩为四臂——锁存期补采样 / 违规拍预判 / **周期到期（每 10 min，与重写限频同节奏；单独放宽非降级门，降级死寂态同样 ≤10 min 重捕获）** / 确认拍（上一拍未锁存签名命中 → 本拍必读，30s 内完成「连续两次」锁存判定）。读尝试即推进周期簿记（读失败不加速重试，每失败周期盲区有界）；健康稳态成本 = 2 子进程/10 min。
- **degraded 死寂死角**：周期读回臂含入降级态 + `healTick` 域读回注入参（channelTick 0.21.3 同款形态，纯函数保持）——降级态机制关闭同样 ≤10 min 重锁存，wire 恢复可见 → App 恢复链在降级态同样可点火。

### Added

- **失速检测（行为兜底第二传感器）**：电量停驻在目标 +2 以上 ∧ 外接 ∧ 未充电 ∧ 通道承载，持续 ≥30 min → 本拍强制域读回（进既有签名/一致机制）+ 触发拍刷新锚点（30 min 节奏封顶防复读风暴）；电量下降即刷新锚点（合法回落恒可辨，不误报）。失速 ∧ 连续 ≥2 次一致读回 → daemon.log 升级 WARN——兜「域文件看着对但充电行为不跟随 / 未知形态」的观测面（已知形态由周期读回先行命中）。
- **doctor 行为启发附注**：`cellar doctor` 第 20 项（关断残留）增加行为启发附注——电量高于上限 +3 ∧ 未充电 ∧ 外接 ∧ 排除两窗/降级驻留/迟滞带三类合法态时，附注「若持续 ≥30 min，充电机制可能被系统关闭（通用页横幅/FAQ Q16）」。数据源为电池快照直读（零 wire 变化）；附注不改检查结论与退出码（「若持续」为启发声非硬判）；与机制关闭 FAIL 臂共存（FAIL 优先展示）。

### Changed

- daemon / CLI / App / 发布脚本四方版本 0.22.3-alpha（wire 字段零变化——本批全部为 daemon 内部判定与 CellarCore 纯函数面）。

## [0.22.2-alpha]

> 背景：0.22.1 的 suppression 自动恢复写 100 被真机实证无效（`setMCLLimit(100)` 不携带开启指令——机制开关状态不受该调用影响，恢复后拉锯依旧）；本批改写 **max(目标, 80)**（非 100 值 = 开启指令，H-A 命题装机即验），并修复走查暴露的三处呈现/授权缺陷。

### Fixed

- **suppression 自动恢复写值修正（H-A）**：恢复写从常量 100 改为 `max(目标上限, 80)`——目标 ≥80 时值即目标一步收敛；目标 <80 时写 80 作开启垫脚石（App 对账补偿臂随后 API 写 100 让域接管，开态写 100 = 保持开）。恢复写成功后的持续锁存态不再冷却重试（仅新边沿/首包/上次失败可再触发），防恢复写与对账补偿互搏、反复重置 daemon 锁存释放检查。决策纯函数下沉 CellarCore（`SuppressionRecovery.openValue` + 重试互搏防护，CellarCoreCheck +6 场景钉死）。
- **「回落中」标签 isCharging 门**：充电上升期（agent 未接管、电量爬坡）不再渲染「回落中 X→Y」——面板/充电控制页/功能概览电量卡三表面同款修复；数据源 1s 遥测快照优先、IOPS 兜底，不可知时保守渲染不变。
- **通知授权补请求**：实证既有安装大多从未收到过授权请求（引导流程早于请求接线，ncprefs 无 Cellar 条目 = 系统设置无条目不可手动加，通知被系统静默丢弃）——通知投递统一入口在投递前检查授权态，notDetermined 即场请求（允许后投递本条，拒绝静默丢弃），四条投递路径全部收敛。

### Added

- **恢复结果通用页横幅行**：机制关闭警示块内追加恢复结果行——成功显示「已自动重新启用（HH:mm）」、失败显示「自动恢复失败，已转手动指引」；锁存释放后随块消失。非通知兜底可见性（通知被拒/忽略时仍可见）。
- **面板自动放电指示**：面板放电区新增自动放电状态行——「自动放电：开启」（振荡熔断生效时「· 振荡保护已暂停」）；全 wire 可选门，缺席不渲染。

## [0.22.1-alpha]

### Fixed

- **「系统设置关闭原生限充机制」自动恢复**：现场实证（2026-10-04）系统设置 UI 把充电上限设为 100% 会整体关闭原生限充机制（FeatureState=0），daemon 的文件层自愈与系统 agent 形成 52 轮「覆写→重写」拉锯且赢不了——agent 以自身通道持有关闭态，裸 defaults 写翻不转。0.22.1 起 App 检测到该锁存即经 agent 自身 API 通道写入 100%（保机制使能）→ daemon 冷却到期（最长 10 分钟）重写域值 → agent 分钟级跟随停在上限 → 读回一致自动解除，端到端最长约 10-12 分钟；恢复写失败时保留原「手动指引」通知兜底。daemon 零改动（仅版本串）、wire 零变化。
- **CLI 版本串修正**：`cellar --version` 停在 0.20.0-alpha（0.20.1 起漏更），现与 DaemonXPC.daemonVersion 同步至 0.22.1-alpha，注释补「随发版必更」提醒。

## [0.22.0-alpha]

### Added

- **能耗统计（统计页新能耗卡）**：基于 Apple 固件侧功率累加器（PowerTelemetryData AccumulatedSystemLoad/AccumulatedBatteryDischarge 定标 ΔAcc×K，docs/SMC-NOTES.md §11.7/§11.8）的差分聚合——采样落库（SQLite Schema v2 单事务迁移，新库直建）→ 查询期逐对差分 → 24 小时/7 天/30 天能耗柱图与摘要（范围总耗电 / 日均 / 电池放电）。累加器在固件侧持续积分，**App 关闭/合盖间隙的能量不丢失**（间隙对如实计入）；无累加器键的机型卡片自动隐藏。卡片全部为**估算口径**（脚注「固件累加器估算」标注，~10% 系统差如实呈现不解释成因）。
- **今日电量区间行**：统计页显示今日电量区间——优先系统侧原生日窗口键（标注「系统记录」，重置时机未知不解释成因）；系统键缺席回落本页样本 min/max（标注「采样」）。
- **累加器复位/长间隙观测（诚实呈现）**：累加器复位（计数回退）的能量对被剔除并以脚注「复位 N 次」标注该期低估；放电通道叠加合理性上限防护（|Δacc| > 对时长×200 W 判复位，防长间隙后巨额假放电）；放电递增对（充电窗语义未定谳）跳过不计不猜符号。App 侧采样器同步记录复位事件与 >10 分钟长间隙日志（观察期实验②③证据，查询指引见 SMC-NOTES §11.10）。
- **<80 执法降级自愈的电池供电门**：降级态每小时自愈探针增加外接电源门——电池供电（含采样缺席）时不再启动必然走超时空转的探针（每次省 ~10 分钟观察窗 + 两笔域写），插电后首拍即探；观察窗语义零变化。
- **「系统设置关闭原生限充机制」系统通知**：该形态此前仅面板横幅呈现——菜单栏独占使用时不可见。现按日程边沿通知同款直投系统通知（非 true→true 边沿 + 首包破例 + 独立 1 小时限频；授权未授予静默降级）。文案首要指引「在 Cellar 重新应用上限」，次选系统设置设具体上限（三分支模型教育，见 FAQ Q16）。
- **通用页风扇节新增 CPU 参考温度行**：读取 SMC Tp00 核心温度作为负载活动参考（负载响应远灵敏于电池温度）——「CPU xx.x °C（参考）」，只展示不触发任何逻辑（充电热暂停判定仍走电池温度原通道）。核心 park 时寄存器归零的不可信读数（<10 °C，docs/SMC-NOTES.md §11.3.1）不渲染；键缺席行隐藏。
- **观察期遥测工具**：`Tools/spike-0.22-telemetry.swift`（只读，acc/ipd 两个子命令）——累加器族全量采样与 IPD 域调研，实验②③④证据回填格式见 SMC-NOTES §11.10。

### Changed

- daemon 版本 0.22.0-alpha（wire 字段零变化——本批 daemon 侧仅内部逻辑门与版本串）。

### 已知限制（诚实边界）

- **估算精度**：K 定标为第一轮（~10% 系统差，点采样 vs 区间积分）；第二轮定标后改 `EnergyScale` 单源常数即全量生效。
- **复位低估**：发生复位的时间段能量按差值低估，仅以脚注计数如实标注、不做补偿。
- **睡眠口径待定谳**：合盖睡眠期间累加器是否照常积分经观察期实验②判读（间隙对的 ΔAcc 无论哪种语义都是固件真实记录的能量，计入恒正确，差别只在解释口径——FAQ Q19）。
- **长间隙叠加复位不可检**：间隙 > ~80 小时且中途复位时，计数反超使复位不可检，该期能量按差值低估且无标注（35 天保留窗内长假合盖理论可达，登记不设机制）。

## [0.21.3-alpha] - 2026-10-03

### Fixed

- **≥80% 目标执法防线空缺根治**（真机实证：系统设置充电上限设为 100% 后充电失控无阻）：violations/strike/重申执法链此前仅覆盖 <80% 通道——本批扩展为编排开关关闭时内部域承载全区间执法（显式放开窗除外），任何目标都有完整防线。
- **域外部覆写 30 秒自愈**（此前 10 分钟行为验证窗、≥80% 则永不）：违规拍读回域文件比对——外部覆写签名（如系统设置写 100%/关闭机制）立即重写恢复 + 不消耗 strike 配额（覆写非通道失效，证据类型区分）；「系统设置 100% 关闭原生限充机制」形态新增检测——持续覆写触发通用页警示与 doctor 检查（含恢复指引），覆写停止后下一拍自动解除。
- **停用残留对账八行表重定版**：修正两处按旧「MCL 80 与域并存无害」假设（已实验证伪——原生限充启用时主导，会顶掉内部域执法）设计的 set 80 路径：编排关停用对账与 fullOnce 恢复分支统一改为 API 写 100（保持机制使能、让域执法）；降级态保留 MCL 80 最后防线。
- **看门狗击杀的域读误分类修复**：超时击杀形态不再误判为覆写签名（退出码白名单）。

### Changed

- 通用页「系统限充执行」说明按开关态分流（开关仅控制 App 内嵌 set 通道，内部域执法不受影响——消除「关了却显示接管」的误导）。
- FAQ 重写系统设置与 Cellar 的关系（三分支模型教育：滑杆为唯一意图源；系统设置请设具体值或交给 Cellar——设 100% 是机制关闭位）。

## [0.21.2-alpha] - 2026-10-03

### Added

- **仪表板电量卡回落进度**：电量高于上限的回落期间，仪表板电量卡显示「回落中 X→Y」进度（与面板/充电控制页同款）——观测补全。
- **功率流向遥测增强**：「系统」节点优先采用系统侧遥测直读键（部分键缺席回退派生）；电池节点功率方向符号完善（受电 +/放电 −）；内部守恒断言（系统输入 = 负载 + 电池功率，27.0.1 活体样本零残差）。

### Changed

- **自动放电语义收紧为降级链伴随动作**：macOS 27 上自动放电现仅在「域重申无效（strike 证据）」时出手（物理打断兜底），不再作为过冲修正器——topoff 域执法健康时过冲由 agent 停充 + 缓降自然收敛（实测与放电同速、零对抗）。**因此 ≥80% 目标不再触发自动放电**（手动「放电到上限」按钮不受影响）；<80% 区间域通道失效时仍是物理兜底。充电中不放电、显式放开窗静默、振荡熔断（2h ≥2 次暂停）等既有保护全部保留。

### Fixed

- CHANGELOG 补记 [0.21.1-alpha] 条目（发布流程遗漏，内容与已发布 release notes 一致）。

## [0.21.1-alpha] - 2026-10-03

> 本条目为发布流程补记（0.21.1 已随 tag `v0.21.1-alpha` 发布 release，CHANGELOG 漏记——0.21.2 批修正）。

### Fixed

- **放电振荡乒乓根治**：真机实证「充电过冲 +2% → 恰好触发自动放电门 → 放电 21 分钟 → 充电恢复 → 再过冲」的自持循环（每轮消耗一次电池循环）——三层修复：①门 a 充电中不放电（agent 未停充时不与充电对抗）；②门 b fullOnce/日程窗内静默（显式放开期不被放电对抗）；③门 c 振荡熔断——2 小时内 ≥2 次自动放电完成即暂停并横幅告警（重新开启自动放电或重启解除）。任何降级形态下循环成本均有硬上界。
- **系统限充设置被覆盖修复**：真机实证关断清理写的内部放开指令（域 100）会静默顶掉用户在系统设置的原生限充上限（设置 85% 实测充至 93% 不停）——废除「编排开关关 ∧ 目标 ≥80 → 域 100 清理」的 0.19.20 残留语义，内部域执法改为覆盖全区间、不受编排开关门（与 <80 区间既有行为对齐），编排开关只门控 App 内嵌执行通道。域目标现在始终跟随 App 滑杆（单一意图源），系统设置的恢复滞回随之生效（过冲后驻留，不再立即反充）。
- **停用语义收紧**：「已停用」状态现在仅指真正的限充停用（域放开）；编排开关不再影响域执法。

### Changed

- 原生限充读回值与 Cellar 目标不一致时，通用页读回行提示「系统设置 X% 已被 Cellar 目标 Y% 覆盖——如需以系统设置为准请调整滑杆」（意图冲突显性化）。
- 停用残留对账期望简化（disable 全开 / 编排关 <80 保留原生 80 兜底），doctor 检测同步。

### Added

- 临时放开（充满一次）期间 `cellar cancel` 现在正确恢复限充（此前为幂等空操作）。
- 关断残留对账连续 3 次失败后自动暂停重试（成功或目标变化复位）。

## [0.21.0-alpha] - 2026-10-03

### Added

- **免 root 限充执行（80–100% 主通道）**：上限设置经 App 内嵌 MCL 客户端免 root 直写（PowerUISmartChargeClient `setMCLLimit:error:` 同款调用面，macOS 27 spike 定谳载体）——**不再需要创建快捷指令**；写入后即时读回校验（读回值与系统设置 UI 一致，三条通道中唯一同步闭环），失配自动重跑。0.20 的快捷指令编排通道降为 fallback（未删除，行为不变）。
- **充满一次（fullOnce）在 macOS 27 复活**：临时放开经 MCL set 100 即时生效，恢复走显式还原（原值锚 + 读回校验）——0.20 在 27 上不可用的功能恢复。doctor 新增检查 19：fullOnce 临时放开残留检测（读回 100 ∧ 策略上限 <100）。
- **CHIE 迟滞备用后端（<80 第二生命线）**：topoff 通道 strike×3 降级后，用户 opt-in 启用 CHIE 适配器禁用迟滞执法（电量超目标+滞回带 → 禁用适配器；回落至带内 → 恢复充电），使 <80 限充在 topoff 失效后仍有执法面；成本诚实告知（约 1 循环/天）。通道不可用（写探针失败/持续合盖/热限制）时落回既有 80% 编排钳。
- **系统校准共存**：以模式指纹识别系统电池校准窗口（黑盒、无公开信号），识别期内三臂全抑制——topoff 执法（strike/重申/自愈推进）、App set 断言、域随写卫生——避免限充执法对抗系统校准；校准结束自动恢复。识别态在面板显示「系统校准中（限充暂缓）」信息横幅。
- **电池温度 Pack 层解析**：Temperature 取值链扩为「顶层 → AppleSmartBatteryPack 层 → SMC TB1T/TB2T 回退」——macOS 27 GA 上 Temperature 仅 Pack 层可见（S4 实测），Pack 层成为主命中路径；SMC 回退保留为第三层纵深防御。
- **面板 sub80 四态明细 + 自愈进度**：功能概览页 sub80 通道状态明细（执法中/已降级/迟滞执法/关闭四态）与自愈重探进度展示；迟滞执法横幅同行承载循环成本告知。
- **macOS 27.0.1 功率遥测字段复活确认（调研）**：0.20 登记的「适配器实时瓦数/系统负载/电池功率三字段缺席」经 27.0.1（26A434）只读探查闭环——字段原键原位复活且活体更新，守恒闭环与物理一致性双验证通过（详见 docs/SMC-NOTES.md §11.7）；解析器键名零漂移，零代码改动自动恢复。

### Fixed

- **原生限充关断残留闭环**：停用限充或编排关断后，系统侧 MCL 原生限充可能残留（读回 ≠ 100 而策略已关）——App 侧态驱动对账自动恢复；doctor 新增检查 20 检测非 fullOnce 的 MCL 残留并给出恢复指引（两项均 27 门控、info 级不抬退出码）。

### 备注

- **诚实边界**：MCL set 路径原生下限为 80（<80 目标被系统以 Code=4 文明拒绝，S3 定谳）——<80 仍走实验性 topoff 通道；校准识别为模式指纹（非系统公开信号），存在误报/漏报可能，且 target 91–94 区间有指纹盲区（真实校准期不抑制，与违规不可区分）；CHIE 迟滞备用后端有充放循环成本（约 1 循环/天）且默认关闭需 opt-in；App 仍为 Developer ID 未签名（ad-hoc），BTM 托管路线受签名限制（0.20.1 登记的托管记录损坏形态仍可能），手工 daemon 路线为主。
- macOS 27 功率遥测字段在 26A428 构建的缺席为构建特有形态，27.0.1 已恢复；AC 态瓦数显示待日常使用自然验证（docs/SMC-NOTES.md §11.7）。

## [0.20.2-alpha] - 2026-10-02

### Fixed

- **观测语义统一**：topoff 通道执法中时，doctor 检查 15 与 `cellar status` 的「原生限充注册残留/未注册」行改判「现行执法（上限 N%）」（0.20.1 修了仪表板，本批补齐 doctor 与 CLI 同语义）。
- **App 侧 launchctl 调用收尸纪律**：面板的 `launchctl print` 解析路径与 daemon 侧同款加固（terminationHandler + read-to-EOF 先行 + 10 秒看门狗），消除大输出下的管道互等隐患。

### Added

- **TopoffState 诚实性持久化**：降级态、strike 计数、关断态、违规/自愈时刻跨 daemon 重启保留——此前重启会「洗白」降级（用户重启后横幅消失但通道仍降级）并弱化 strike×3 防线。瞬态字段（域写簿记/验证窗计数）保持重启重探——首拍幂等重写兼作停机期间域漂移的对账。损坏文件静默回退 fresh，不影响执法。
- **超限轻量重申**：电量超过上限 +2% 的违规带内，每 5 分钟向系统执法代理重发一次「立即重读」通知（不重写域值、不消耗 strike 配额、不影响既有重申/降级机制）——恢复充电场景的「超上限充电」体感窗口从实测 ~15-20 分钟压缩至 ~5 分钟级。
- **打包脚本迁移 macOS 27 真实命令**：dmg 构建从弃用的 `hdiutil create` 迁移至 `diskutil image create from`，并内建「产物可挂载 + 拖拽布局完整」门禁，坏产物不再流出。

## [0.20.1-alpha] - 2026-10-02

### Fixed

- **守护进程整体挂起两连（P0 死锁根治）**：域写/通知的子进程等待 `waitUntilExit` 会在调用线程内嵌 RunLoop——主线程心跳回调重入持锁路径造成 psynch 死锁（真机两次复现：违规重申与放电收尾拍，sample 线程栈定谳），表现为 App/CLI 全部失联。子进程捕获全面改用 terminationHandler + 信号量（内部 GCD 线程回调，不触碰调用方 RunLoop），配 read-to-EOF 先行与 10 秒看门狗；CLI 侧 launchctl 调用同款纪律。
- **手工路线守护进程被系统反复顶掉（BTM 损坏记录）**：ad-hoc 签名 App 的托管注册记录可能生成即损坏（spawn 永远失败），系统后台项管理周期性对账（10 分钟～1 小时）反复以同名 label 重新提交——顶掉手工 daemon 并使 `sudo cellar install` 报 Input/output error。install 失败时自动检测该形态并给出确定性恢复指引（面板卸载 → `sfltool resetbtm` → 重跑 install）；重试改为 3s/10s/30s 退避。doctor 同步识别该形态（原「重启或 install 恢复」指引在此形态下是死循环）。
- **doctor 检查口径矛盾**：「daemon 未运行」（XPC 探测）与「已注册且运行中」（注册检查）并存——XPC 无响应时注册项如实注明（可能挂起/版本不符）并给出 `kickstart` 恢复命令。

### Added

- **心跳停摆自愈**：daemon 内置独立看门狗——主循环停摆超过 150 秒自动落盘遗言并以非零码退出，launchd 立即重拉（此前挂起形态需人工 kickstart）。睡眠唤醒后的一次无害重启属预期（秒级恢复）。
- **放电关键事件持久落盘**：启动/拒绝/终态/监护缺失终止/取消/崩溃恢复全部直写 daemon.log——此前只进内存环，进程消失后不可溯源。

### Changed

- **文案诚实化**：topoff 通道执法中时「原生限充注册残留 N%」改判「现行执法（上限 N%）」（旧语义来自编排时代）；macOS 27 上后端行改为「27 通道：充电执法经 topoff 域 · 放电经 CHIE」（通道正常时不再显示「不可用」）；doctor 探测措辞按运行身份分流。

## [0.20.0-alpha] - 2026-09-30

### Added

- **放电控制面在 macOS 27 复活（CHIE 后端）**：macOS 27 移除 CHTE 系 SMC 充电控制键后放电一度「不支持」——本版新增 CHIE 独立控制面（探测序 CHTE → Legacy → CHIE，同值写探针确认可写），放电全链路在 27 上恢复：启动、保活、完成判定、终止/取消真实还原、崩溃/恢复失败残留巡检兜底。配套**合盖拒绝闸**：合盖状态拒绝启动放电并如实告知原因，运行中检出合盖自动中止还原（防黑屏放电）；doctor 新增 27 放电控制面检查项。
- **<80% 限充（实验性）**：滑杆 60–79% 经系统原生限充通道真实执法——固件级回落、睡眠存活、不受原生 80% 硬限钳制。UI 带实验性标注（经由系统私有偏好域执法，macOS 更新可能使其失效；失效时自动回退 80%）与回落进度行（「回落中 82%→75%」——进度语义不承诺时长，回落斜率与负载强相关）；执法未生效时自动重申（3 次封顶）→ 如实降级回 80% 上限并横幅告知，每小时自愈重探，恢复即自动回到 <80 执法。≥80% 目标照旧走编排通道，并随写偏好域双保险（编排即时生效 + 系统每分钟跟随）。macOS 26 及更早平台行为零变化。
- **编排读回校验**：快捷指令执行成功后即时读回系统原生限充值（App 内嵌只读客户端，用户会话非 root 可读，读回值与系统设置 UI 一致）——与目标一致即时确认；不符自动重跑（2 次，间隔 5 秒）→ 仍不符如实告警；会话内多次失配自动停用重跑、转纯行为验证。通用页编排节新增「当前生效上限（读回）」展示行。
- **面板风扇「已停转」渲染**：转速 0 rpm 时第三行风扇格显示「已停转」而非「0 rpm」（实测确认 0 是有效读数而非传感器缺席——低温静息停转为正常形态，起转恢复数字）。

### Fixed

- macOS 27 上放电功能误报「不支持」→ 经 CHIE 控制面恢复可用（26 及更早经既有控制面，行为不变）。
- macOS 27 上 <80% 目标被钳制在 80% 仅编排标注 → 经系统原生限充通道真实执法（0.19.20 的编排通道保留为 ≥80% 执法面）。

### Changed

- 守护进程能力清单在 27 上按 CHIE 探测结果扩展（discharge / autoDischarge / sub80）：面板放电按钮、自动放电开关、<80 滑杆段随能力如实显隐；自动放电开关在 27+CHIE 机型恢复可见可关。旧版 daemon + 新版 App 组合自动回退既有形态（钳 80、按钮隐藏）。
- doctor 新增：27 放电控制面检查、<80 偏好域状态与残留检查项。

### 备注

- **诚实边界**：<80 限充依赖系统私有偏好域，Apple 可能随系统更新改变或移除该通道——失效时自动回退 80% 并横幅告知，不会静默失效。Apple 电池校准期（强制充满）不受本应用控制：执法重申以 3 次为限，之后诚实降级（完整识别规划于 0.20.1）。
- macOS 27 GA 上系统侧不再提供功率遥测字段（适配器实时瓦数/系统负载/电池功率三字段缺席）——适配器实时瓦数、功率流向数字与功率统计在 27 上如实降级为缺席，其余监控功能完整。
- **关闭 <80 限充或卸载前请先恢复**：把上限滑回 ≥80%，或在系统设置中关闭原生限充——该设置无法被应用程序化彻底移除（详见 FAQ）。
- macOS 27 实测记录与证据工具：docs/SMC-NOTES.md §11、Tools/spike-ga-*。

## [0.19.20-alpha] - 2026-09-16

### Added

- **限充执法恢复（macOS 27 编排通道）**：macOS 27 移除了 SMC 充电控制键族后，本版通过系统快捷指令通道恢复限充执法——守护进程负责决策（充电策略与日程 → 目标上限 → 行为验证重申），App 侧执行 `shortcuts run`。**一次性准备**：在快捷指令 App 新建指令，添加动作「设定电池充电上限」、参数选「输入快捷指令的信息」、命名为「设定电池充电上限」；然后在 Cellar 通用页打开「原生限充编排」开关即可。
- **充电日程恢复（macOS 27）**：日程命中改写目标上限并经编排通道执法；「放开充电」类条目在 27 上以「目标 100%」等价表达。
- **通用页编排节**：开关、快捷指令名自定义、执行状态与错误展示；doctor 新增「编排通道」检查项。
- 充电滑杆/日程在 27 上低于 80% 的目标按原生最低 80% 编排并如实标注（原生系统硬限 80–100%）。

### Changed

- macOS 27 上「充满一次」暂不可用（平台无执法通道，充满语义请将编排目标设为 100%）；原生限充检测在 27 上如实显示为「注册残留」而非现行上限。
- 守护进程能力清单在 27 上如实上报编排能力（此前为空清单）。

### Fixed

- 编排目标值变更不受冷却限制即时生效；同一目标的重申带 10 分钟冷却与悬挂超时（TTL），App 退出期间的请求不会重复执行（token 幂等）。

## [0.19.11-alpha] - 2026-09-16

### Fixed

- **热修：点击菜单栏图标导致 App 退出**（0.19.10 回归）：0.19.10 将菜单栏场景改为 `MenuBarExtra(isInserted:)` 形态（为修图标默认不渲染），真机走查发现 macOS 27 运行时上点击图标拉起面板时系统写入 `isInserted`，常量 binding 不吸收写入，系统侧认定插入被撤销，唯一场景移除后 App 干净退出（无崩溃报告）。本版回退该形态；「图标默认不渲染、首次点击后出现」的求值延迟症状随之回归（非致命），待 CI macos-27 构建环境就绪后以 27 SDK 产物重验。0.19.10 的其余修复（能力诚实化、只读监测、菜单栏数字、风扇源解锁）不受影响。

## [0.19.10-alpha] - 2026-09-15

### Fixed

- **macOS 27 能力诚实化**：Apple 在 macOS 27 移除了 SMC 充电控制键族，守护进程降级只读时曾把能力清单停在「未上报」态，面板永久显示「正在探测放电支持」、通用页自动放电误显「需升级守护进程」。现平台无后端属稳定终态：能力如实上报为空清单，相关界面如实显示「不支持」；同时不再丢弃 SMC 连接——风扇监控、MagSafe LED 检测、温度源探测恢复可用前提，且不随 tick 重复重探（进程内终态短路，client 异常丢失时自愈重建）。
- **只读模式监测恢复**：后端缺席曾让 tick 第一步即早退，电量采样与状态上报整条停摆——菜单栏电量数字因此永不显示。现后端缺席时保留采样观测段（电量变化事件、状态供给照常），仅停用执法段；菜单栏数字恢复。
- **风扇温度源选择解锁**：CPU 表面温度源不可用的机型上（macOS 27 对 Ts 键族的访问受限）温度源选择器曾被整体禁用，无法切回电池温度源。现仅「未探测」态保持禁用；「本机不支持」态解锁选择器——可切换电池源（经 TB1T/TB2T 链）恢复风扇策略，误选不可用源时守护进程拒绝并透出原因。
- **菜单栏图标声明形态**：改用 `MenuBarExtra(isInserted:)` 形态（macOS 27 SDK 下自定义 label 的既定形态，spike 实证五形态即时渲染），改善图标默认不渲染、首次点击才出现的求值延迟症状；真机表现为最终裁决。

### Changed

- SMC 键位探针（Tools/m0-smc-probe.swift）：后端判定行按实际命中的控制键输出，修正健康 Tahoe 机型（CHTE+CHIE 双命中）的误报条件。

## [0.19.9-alpha] - 2026-09-15

### Fixed

- **macOS 27 遥测恢复补全（gauge 字段族迁移）**：0.19.8 重定位温度后，doctor 仍报 `missingRequiredField("DesignCapacity")`——macOS 27 把 DesignCapacity（必填）/NominalChargeCapacity/AppleRawCurrentCapacity（健康度输入）等 gauge 字段族一并迁入了 `BatteryData` 子字典。现解析器查找顺序改为「顶层优先（macOS 26 及更早零变化）→ BatteryData 子字典回退」，对全部必需与相关可选字段生效——后续同族迁移不再断监控。类型错误仍在命中字典内原地抛出（不跨字典掩盖数据损坏）。

## [0.19.8-alpha] - 2026-09-15

### Fixed

- **macOS 27 兼容：电池遥测恢复**——macOS 27 移除了 AppleSmartBattery 顶层 `Temperature` 键，温度作为必填字段导致整个电池快照解析失败（面板/仪表板「遥测不可用」、统计停摆、风扇采样异常、doctor 读数 FAIL）。现温度源重定位：优先沿用 ioreg `Temperature`（macOS 26 及更早，行为零变化），缺失时回退 **SMC TB1T/TB2T 电池温度传感器**（均值，10–90 °C 合理域门照 CpuSkinSensor 纪律）；双源皆缺才报错（错误语义不变）。温度不再能让监控整体失效。
- **doctor 对 macOS 27 无后端状态的诚实提示**：macOS 27 移除了 CHTE 系 SMC 控制键（第三方限充生态普遍受影响，见 AlDente Issue #1775），充电执法能力暂不可用——doctor 后端/控制键检查现会明示这一点（监控功能不受影响）。执法恢复（powerd 原生策略路线）在后续版本。

### Changed

- **CFBundleVersion 随发布自动递增**（数值 = major×10000+minor×100+patch）：此前恒为 "2"，导致 BTM 无法区分新旧 App bundle——macOS 27 升级回放远古守护进程注册抢占标签的事故促成因子。

### 备注

- 充电执法后端（SMC CHTE 系）在 macOS 27 上被系统移除，限充执法暂不可用——监控、健康度、统计、风扇观察正常；恢复路线见项目主页。
- 仪表板温度卡副标更正为「电池组 · SMC 传感器」（原「B0AT」标注与实际数据源不符，v0.18 起登记）。

## [0.19.7-alpha] - 2026-09-14

### Fixed

- **通用页风扇节「跳回默认值」显示陈旧（播种回灌）**：风扇滑杆/温度源 Picker 的值仅在视图首次创建时从守护进程状态播种一次——App 冷启动后状态到达前打开通用页，控件会持续显示出厂默认（电池温度源/37 °C），直到切页重建。现 daemon 状态首次到达时全量回灌（仅到达沿触发，不干扰在拖值）。该显示陈旧正是历史升级中「重装后设置变回默认」体感的成因（陈旧期交互会把陈旧值写回）。
- **调整任一滑杆时整节控件闪烁（细粒度 pending）**：原实现任一风扇参数提交都会禁用整节（含勾选框），回包后恢复——视觉上「闪一下」。现仅被提交的控件在自身往返期间短暂禁用，其余控件（含勾选框）全程可用；配套 fan 专用提交通道：飞行中的新提交进入单槽队列（latest-wins）在回包后自动补发，杜绝并发提交被静默丢弃。跨节副作用一并消除：风扇节不再随其他节操作（校准/放电等）的忙碌态禁用。

### 备注

- 已知边界：飞行窗口（数十至数百毫秒）内对另一控件的连续两笔提交取最后意图（latest-wins）；重试路径（横幅重试钮）与排队通道共用同一入口语义。
- daemon/充电控制路径零改动；golden 快照 330→336（新增 pending 形态 6 张，既有 330 张字节级零扰动）；场景 600/l10n 439/coverage 90.76% 不变。

## [0.19.6-alpha] - 2026-09-13

### Fixed

- **自动放电重插门重武装（意图性降限开门）**：走查实证——日程窗口降限（如 18:00 切 75%）后电量漂浮在日间上限值，因自动放电被「完成后须拔插适配器」的重插门挡住（该门早于日程功能存在，降限意图无法重开它）。现策略汇聚点 `applyPolicyLocked`（upperLimit 整策略赋值唯一落点）新增上限观察器：有效上限下调即重置重插门并留 info 日志，下一 tick（≤30s）自动放电按既有触发链（余量 +2、30 分钟冷却）接管。覆盖日程进窗 / 退出恢复更低 base / 滑杆 / 日程配置修改四来源；SIGHUP 重读更低限同链生效（含持久化失败回落分叉）。

### 备注

- 重插门在无降限时语义不变：完成一次放电后仍需拔插适配器或重启 daemon 才可再次自动触发（防乒乓语义保持）。
- 已知边界：放电运行中滑杆降限先取消在轨动作并记 30 分钟冷却，重武装后最迟 30 分钟接管；放电运行中 SIGHUP 降限的组合延迟兑现（保守无害）。
- wire/XPC/UI 零改动；golden 快照 330 零扰动；场景 593→600（`Discharge.limitObservation` 判定域 + 观察器组合时序）；coverage 90.76%。

## [0.19.5-alpha] - 2026-09-11

### Fixed

- **流向判据陈旧防御（校准充满相方向反转事故收口）**：实测 `BatteryPower` 属 ~25-30s 节流的遥测字典，而 `isCharging` 是 1s 快照字段——0.19.3 起「电池补入」由 BP 符号单独裁决，充电起步瞬态（校准充满相、插电、充满一次、下调限值恢复充电）中旧代 BP（负）压过新 isCharging（true），方向全表面反转（现场：充电 ~40 W 却显「电池补入 −25.3 W / 系统 89.2 W」，真实负载仅 ~24 W）。现「电池补入」需**连续两帧 BP < −50 mW 且确认遥测换代**才成立，并带锁存（稳态字典不动也维持，原始弱适配器补差场景不受影响）；**未确认冲突窗口** kind 跟随最新策略态（方向词/徽章不再反转），电池边与系统负载如实空缺不造数，直供边以「直供 · SP W」如实呈现适配器输入。判定/写回为双槽时序（消费面恒用上一帧三元组，防自比恒未换代）。

### 备注

- 遥测字典内恒等式（`SystemPowerIn = SystemLoad + BatteryPower`）精确成立是本修复的判据论据：字典为单代相干样本，换代后的 BP 必然可信；代际更替由相邻帧 (SP, BP) 值比对检测。
- 判据仍收敛于纯函数 `flowDiagramModel`（前态三元组入参，默认 nil 零回归）；四消费入口（面板流向行 / 状态行两段 / 仪表板系）全部透传，无第五入口。
- 全门禁：593 场景（+9，旧场景 3/4/5/16/20 改带前态构造、断言保持）、330 张快照（+12 unconfirmed 全新；`StatusLine_assist` ×6 构造传前态保持零 diff；其余 318 张零 diff）、l10n 439 零增减、状态机覆盖率 90.74%。
- 已知形态（如实登记）：确认前的一代（≤~30s）方向词可能短暂跟随策略态；ε 边界抖动可能引起逐帧形态交替（每帧均如实）；字典停更极端场景下确认门不闭合——方向始终正确、数字如实少显。
- 登记观测项：StatsSample 增补 BP/SP 字段（历史复盘能力）、校准窗口 ioreg 采样脚本、`PowerFlow_assist` 3 张 golden 的环境渲染漂移（容差内，与本批正交）。

## [0.19.4-alpha] - 2026-09-11

### Fixed

- **补入态显示语义统一（0.19.3 已知形态收口）**：面板功率流向行、状态行电源段、电流方向词、主窗口头栏徽章、藏酒环 AX 摘要（面板 + 主窗口）、适配器卡状态词、藏酒环闪电徽标——全部从 `isCharging` 策略位切换到 `FlowDiagramKind` 实测裁决（`PowerFlow` 三态枚举退役删除，全 App 流向判据归一）。补入态（弱适配器 + 高负载，`IsCharging=Yes` 而电池实测放电补差）下不再误显「充电中」：流向行画电池→Mac 左向箭头（warning 色）+「电池补入」词 + 放电向功率；电源段「外接 · 电池补入」；电流方向词「放电」（与电池卡负号一致）；徽章「电池补入」；适配器卡「直供 + 电池补入」；时间瓦片按电池语义外推「预计可用」。
- **电流方向词两处语义修正（如实登记的行为差异）**：① 拔电瞬态（`isCharging` 暂留 true）方向词由「充电」翻转为「放电」——`ext=false` 恒落 battery 态，方向词与实测一致（旧边界为沿用陈旧标志位的妥协）；② 遥测在场且 `|BP| ≤ 50 mW` 的零流子情形，电源段词/方向词/徽章/徽标由「充电中」族翻为「已停充」族——0.19.3 登记的徽章/图形分叉随统一收口一并消除。

### 备注

- 判定零新增：全批复用 0.19.3 钉死的 `flowDiagramModel` 判定表，新增仅 `flowModel(of:)` 快照便捷投影与 `currentDirection(kind:)` 四态映射；`currentDirection` 二参版与已弃用的 `currentDirectionWord` 一并删除。
- 面板流向行功率数字与形态同源：遥测裁决时取遥测 `|BP|`（与三角图边标签一致），遥测缺席回退 `V×I`（既有行为）。
- 全门禁：584 场景（+6 净增：投影等价性 ×2、方向四态映射 ×4；用例 92/108 迁移为 kind 版并改写期望）、318 张快照（+12：`PowerFlow_assist` / `StatusLine_assist` 各 6，复刻真机现场 SP 29.8 W / BP −22.6 W / 协商 32 W；既有 306 张零 diff 实证）、l10n 439 key（+8）、状态机覆盖率 90.59%。
- 无配置项 / 线协议变更；升级后限值 / 风扇 / 日程 / LED 配置原样保留。
- 方案与评审记录：docs/plans/phase5-0.19.4-assist-wording.md（本地，R1 REVISE 九条处置 → R2 PASS 定稿）。

## [0.19.3-alpha] - 2026-09-09

### Fixed

- **功率流向数字跨源不一致修复（三角图三边恒守恒）**：适配器节点与系统节点取自硬件遥测（节流 ~25-30s），电池边取电池 V×I（App 侧 1s 采样）——两个不同龄的源在负载/充电态变化时必然对不上（走查五张截图实测源差 0.0 / 0.3 / 1.6 / 17.3 / 1.6 W）。现外接态三条边的功率数字**一律取自同一遥测快照**（遥测缺席回退 V×I；电池供电态维持 V×I——单一路径、方向由外接态唯一确定）。电池边同时恢复既有 0.05 W 显示阈值（不再产出「−0.0 W」）。
- **新增「电池补入」形态**：弱适配器 + 高负载时系统保持 `IsCharging=Yes` 而电池实际放电补差，旧实现按策略位画出不存在的「适配器→电池」充电流并标 `+6.5 W`（诱发 `36.4 + 6.5` 的错误加法；真实守恒为 `29.9(适配器) + 6.5(电池补入) = 36.4(系统)`）。现外接 + 实测 `BatteryPower < −50 mW` → 画 直供边（标适配器实际输出）+ 电池→系统边（标「电池补入 X W」），`直供边 + 电池边 = 系统节点`。实测符号裁决，不再由策略位派生。
- **电池规格卡符号与流向图同源裁决**：功率/电流行正负号改由实测形态决定（受电 `+` / 供给 `−`），不再由 `isCharging` 强制；功率行在取遥测值时标注「功率 · 遥测」。
- **适配器「额定」改「协商」**：`AdapterDetails.Watts/Voltage/Current` 是 PD 协商档位（活体实测：合同 28V×4.99A=140W 而实际输入 20.77W），非铭牌额定、非实时输出——适配器卡行与面板状态行措辞改为「协商」。

### 备注

- 数据层无恙：遥测内部恒等式（`SystemPowerIn = SystemLoad + BatteryPower`）在走查五张截图**全部精确成立**，缺陷只在显示层的取数源与符号派生。
- 判定逻辑下沉纯函数 `CellarCore.flowDiagramModel`（+19 场景钉死判定表、回退等价性与边界：ε=50mW、|BP|==50 落零流、`loadW<0` 不造数、V×I<0.05 无标签）。
- 全门禁：578 场景、306 张快照（+6 assist 全新；6 张 `StatusLine_telemetry` 因「额定→协商」措辞变更登记 regen，其余 294 张零 diff）、l10n 431 key（+3）、状态机覆盖率 90.57%。
- **已知形态（非缺陷，独立批跟进）**：补入态下**面板**流向行/电源态词/电流方向词、以及**主窗口**头栏徽章「充电中」与适配器卡状态词「直供 + 充电」仍由策略位派生，与本批主窗图形并存——同一根因（策略位 vs 实测流向），需 `theme.word` ×3 风格词汇决策，留作后续批；ε 带内（|BP| ≤ 50mW）徽章「充电中」而图形无电池边，同属该清单。
- 电池卡「功率 · 遥测」行取遥测值（~30s），电压/电流为实时读数——两者在遥测窗内可有 ≤10% 差（同一物理量的两个采样时刻）。

## [0.19.2-alpha] - 2026-09-09

### Changed

- **功率流向图流光点 30fps 上限钳制（主窗口可见态 CPU 优化）**：`TimelineView(.animation)` → `.animation(minimumInterval: 1/30)`（macOS 12+ API，包平台 13 满足，本机 SDK swiftdoc 语义核实=「更新频率不快于该间隔」）。`.animation` 缺省跟随屏幕刷新率（60Hz / ProMotion 120Hz），每帧全量 Canvas 重绘（节点+边+标签+光点）是主窗口仪表板可见态持续 CPU 的最大单项；钳 30fps 后 60Hz 屏帧成本减半、120Hz 屏减 3/4。**替代 v1.2 验收标准「60fps 目标」**（本地私有 plans 文档不改历史，判据更替在此记录）。

### 备注

- 光点相位取绝对时间（周期恒 1.9/2.0/2.6s），降采样只减帧数不减周期——视觉无差；静帧/reduceMotion/快照路径零改动：300 张快照零 diff、559 场景、l10n 428 key、覆盖率 90.43% 全绿。
- 复核方法记录：TimelineView 全库唯一消费点经 `command grep` 确认——ugrep 包装尊重 .gitignore 会静默跳过 docs/，全库检索须防此类假阴性。
- 同批评估不采纳：daemonStatus 发布等值去重（收益不可测——全表面关闭实测 0.0% CPU、可见态重渲染大头为遥测采样与本动画；且该状态管线为 0.19.1 刚修复面，风险收益不成比）。
- 本项源自外部资源分析工具误诊的排查收官（其「4s 常驻轮询/每次刷新含 SQLite 写/UpdateCycle 库」前提均与代码不符，静息实测 0.0%）；部署后验收：主窗口仪表板可见态 `top -pid $(pgrep -x Cellar)` 前后采样对比 + 光点平滑度目视。

## [0.19.1-alpha] - 2026-09-08

### Fixed

- **菜单栏电池图标电源徽标冻结修复（插拔电不刷新、点击面板才更新的根因）**：电池形态的充电闪电/维持插头徽标取值链把 App 侧遥测快照 `batterySnapshot` 排在 IOPS 实时电源态之前，而快照只在面板/主窗口可见时采样且停采样时从不清空——面板关闭后最后一次采样值被永久冻结：拔电后闪电不消失、插电后不显插头，点击面板（重开遥测）才刷新。现 `refreshCadence()` 在全表面关闭时即时清空快照，电池形态自动回退 IOPS 活数据（`powerOverride`，含 1.5/5/15/30s 复查阶梯）+ `daemonStatus` 百分比；配套在途采样竞态守卫（关面板瞬间已起飞的采样不得把可见时刻的值重新冻进快照）。
- **取值链纯函数化**：电池形态取值链抽至 `CellarCore.menuBarBatteryForm`（与原实现逐字段等价），由「电池形态」域 8 个新场景钉死回退链与优先级（场景总数 559）。

### 备注

- 数据链本身无恙：IOPS 事件订阅、daemon 插电即时执法（≤1-2s 恢复充电）均按既有设计工作，坏的只是图标的取数优先级与快照生命周期；「插头→闪电」的间隔是系统真实起充节奏，显示如实跟随。
- 面板/主窗口可见时的行为零变化（1s IOKit 采样）；重开面板首帧可能短暂呈现「遥测不可用」降级形态（有界于一次采样时长，随即被即时补采样覆盖）——用瞬时降级换永久陈旧，方向正确。
- 快照 300 张零扰动、l10n 428 key 零增减、状态机覆盖率 90.43%（阈值 90%）。

## [0.19.0-alpha] - 2026-09-08

### Added

- **双风扇同步接管（Phase 5 v1.12）**：风扇智能降温的 boost 介入从「仅 F0」扩为「F0+F1 每风扇槽位状态机」——同开关、同策略、同阈值驱动两扇，各扇按各自 [Mn, Mx] 独立 clamp（F1Mn=1522/F1Mx=5777），进入/冲突检测/能力验证全槽位独立（诚实隔离：一扇失败不拖累另一扇，三连败自动停用该扇回到系统自控）。单风扇机型行为零变化（F1Mn 键缺席 sticky 识别，零额外 SMC 流量）。
- **F1 写通路 spike 实测 GO**（前置门，Tools/spike-fan-f1.swift）：F1Md=1 解锁 → F1Tg=3650 直写 60s 全窗驻留、转速跟随（T+6s 起 min=3620.9 ≥ 阈 3350）、还原干净；Md=0 直写固件即时拒绝（与 F0 同构镜像）。新事实：F1Md 锁存延迟 ∈(100,400]ms——既有 verifyLadder [100,300,800]ms 第二档覆盖，生产零调参。
- **doctor 检查 12 扩面**：F1 键族在位矩阵 + F1Md/F1Tg 现态（同款「配置开启=合法介入态 INFO / 关闭态≠0=残留 WARN」分流）；风扇区第二风扇状态行（secondFanPresent 时左/右双行各自带状态词与目标转速）。
- **XPC 载荷向后兼容**：FanStatus 追加 secondFanPresent/State/TargetRPM/CurrentRPM 四可选字段（新 App + 旧 daemon → nil 隐藏第二行；旧 App + 新 daemon → 忽略未知键，线上字节形态零新增键）。

### 备注

- 决策纯函数层（FanGuard）零修改复用——签名本就按键无关参数化，既有风扇域测试场景全部零修改即回归门。
- 无新增配置项、policy.json 零迁移（升级后限值/风扇配置原样保留）。
- 仍为 boost-only 红线：只抬高不压低，静息交还系统；释放统一 Md=0 规范值。

## [0.18.7-alpha] - 2026-09-07

### Fixed

- **菜单栏电池图标徽标缺失修复（第六轮，自绘位图路线定版）**：0.18.6 五档符号方案的充电/维持徽标（第二个 Image）仍被菜单栏 label 渲染管道丢弃（真机截图实证：电量填充渲染而徽标消失）。本轮以**最小 App + 真菜单栏截图对照 spike** 一次性实证七种候选形态：`Image(nsImage:)` 自绘位图整体渲染、位图内合成元素全部可见、非模板彩色位图显色；双 Image 平铺的第二个必被丢弃（复现）。据此电池图标改为**单一自绘 NSImage 位图**：电池轮廓 + **连续比例填充**（六轮以来首次回归 demo 设计的连续形态，0.18.6 五档量化退役）+ 充电闪电/维持插头徽标合成进位图（destinationOut 挖对比环，任何填充量下可读）+ 低电量（< 15%）红色实绘（非模板位图，spike 实证显色）。
- **部署修复**：install 版本核对报错方向修正前先解决 CLI 半旧构建问题（`swift build -c release` 完整重建后三方版本一致）。

### 备注

- 菜单栏 label 渲染边界定版补全（六轮实证链）：除裸 Image/Text + HStack 平铺外，`Image(nsImage:)` 单位图为**唯一可行的复合形态**——填充、徽标、着色全部在一张位图内合成。
- 生产渲染器代码原样抽入 spike 编译并逐状态像素验证后上车（流程中抓出 NSBezierPath 合成参数与 rep.size 回设两问题）。
- 仅菜单栏 label 改动，充电执法路径与 App 层组装零改动。

## [0.18.6-alpha] - 2026-09-07

### Fixed

- **菜单栏电池电量图标真机走查修复（第五轮，五档符号 + 徽标平铺）**：0.18.5 双层裁剪方案真机实证两层不渲染——只有底层空腔轮廓上屏（电量恒显空），顶层 `frame/clipped` 裁剪填充层与 `ZStack/offset` 覆盖定位徽标层均被菜单栏 label 渲染管道丢弃。现收敛为**五轮实证唯一可靠形态**：电量按就近映射取五档符号（`battery.0/25/50/75/100percent`，阈值 12.5/37.5/62.5/87.5，最大误差 ±12.5%，80% → 75percent 不顶满），充电闪电/外接维持插头徽标改 HStack 平铺同级排布。
- **徽标符号修正**：0.18.5 使用的 `plug.fill` 在 macOS 26 不存在（`NSImage` 探测 MISSING，缺失符号渲染为空）——改用实测在位的 `powerplug.fill`；徽标符号经运行时存在性校验，缺失自动降级为无徽标（不伤电池本体显示）。

### 备注

- 菜单栏 label 渲染边界定版（五轮实证链）：裸 `Image(systemName:)`/`Text` + HStack 平铺 ✅；`variableValue`（恒满格）、`Canvas`（不渲染）、`frame/clipped` 裁剪层、`ZStack/offset` 覆盖层 ✗。连续比例填充在该管道无可用机制，NSImage 位图路线留待后续 spike 实证评估。
- 低电量（< 15%）红色沿袭 alert 分支 `.renderingMode(.original)` + `foregroundStyle` 在产先例。
- 仅菜单栏 label 改动，充电执法路径与 App 层组装零改动；既有快照零修改（App 层无 golden 覆盖，走真机走查门）。

## [0.18.5-alpha] - 2026-09-07

### Fixed

- **菜单栏电池电量图标形态修复（第四轮，双层 SF Symbols 裁剪）**：0.18.4 的 Canvas 自绘在菜单栏 label 不渲染（图标不可见）——改用底层空腔轮廓 + 顶层满格电池按电量比例宽度裁剪的全 Image 路径。（后续 0.18.6 真机实证该裁剪层亦不被渲染，已再修正。）

### Changed

- 充电日程全天窗口收尾：守护进程侧拒绝文案同步（0.18.1 遗留）。
- 退役 Canvas 版电池图形组件（MenuBatteryGlyph，被双层裁剪方案替代）。

### 备注

- 本版 CHANGELOG 条目在发布提交中遗漏，0.18.6 补记。

## [0.18.4-alpha] - 2026-09-07

### Fixed

- **菜单栏电池图标充电态恒满格修复（第三轮，自绘方案）**：前两轮依赖的 SF Symbols `variableValue` 电量填充在菜单栏 template 单色渲染下不可见（符号默认形态即满格轮廓）——本轮改为 **Canvas 自绘电池组件**：外壳描边 + 端子 + 按实际电量比例的内部填充，逐元素可控不再依赖系统符号渲染行为。
- **状态标识入电池**：充电中显示中央闪电挖空（透出菜单栏背景，原生充电图标同款观感）；外接未充电（停充维持）显示插头挖空；电池供电无标识。
- **低电量告警**：电量 < 15%（具名常量）填充转红；低电量 + 充电为红填充 + 白闪电实绘（对比度最大）。

### 备注

- 停充维持、15-35% 部分填充区间：中央标识落在填充之外时无可见标识——为「挖孔只作用于填充」的固有语义（与原生图标一致），登记备查。
- 本修复仅菜单栏 label，App 层组装；既有快照零修改。

## [0.18.3-alpha] - 2026-09-07

### Fixed

- **菜单栏电池图标充电态恒满格修复**：充电中原走 `battery.100percent.bolt` 单体符号（该符号不支持电量填充，恒显满格）；现全状态统一为随实际电量连续填充的电池图形，充电语义改由叠加的小闪电徽标承载（放电/维持由填充电量自然表达）。
- **系统负载显示语义修正**：外接供电时「系统负载」原直显遥测 `SystemLoad` 字段——实测该字段语义与「系统负载消耗」不符（静息显示 86.9W 虚高，且与适配器输入/电池充电功率违反守恒）；现改为**守恒推导值**（适配器输入 − 电池充电功率，两字段均已物理验证），静息合理区间 ~20-30W。

### 备注

- `SystemLoad` 字段真实语义登记 v1.12 考证（spike 控制变量实测）。
- 功率闭环自检口径更新：适配器输入 ≈ 系统负载（推导） + 电池充电功率。

## [0.18.2-alpha] - 2026-09-07

### Fixed

- **功率流向充电态边标签语义修正**：充电中适配器→系统边误显「直供 · 总输入 W」（与电池充电边并排诱发错误加法）；现充电态显示该边真实流量「系统负载 · X W」（遥测 SystemLoad 字段），停充态「直供」语义保持不变。
- **系统节点充电/停充态补实测负载**：外接供电时系统节点原显「—」；现遥测在场显示实测系统负载（W），遥测缺席仍显「—」不造数。

### 备注

- 功率闭环自检：适配器输出 ≈ 系统负载 + 电池充电功率（遥测三字段恒满足）。「额定 140 W」为适配器能力上限，非当前总输出。

## [0.18.1-alpha] - 2026-09-07

### Added

- **充电日程支持「全天」窗口**：结束时间新增「24:00」档——00:00–24:00（或开始 = 结束任意相同时刻，自动归一）即全天生效；守护进程窗口判定算法同步扩展，星期与互补组合语义不变。
- **日程「待生效」标注**：充电日程列表双态标注——当前命中的条目显「生效中」，其余已排程条目显「待生效」，消除互补日程「为什么只有一条生效」的困惑。
- **面板风扇来源标注**：左/右风扇转速旁显示当前控制来源（系统 / Cellar）——未达阈值时的底速运转是系统自控行为，一目了然。

### Changed

- 充电日程时间选择改为固定高度内滚弹出（不再撑出窗口）。
- 移除充电控制页的重复校准入口（校准页保留完整功能）。
- 主窗口标题栏不再显示「芯仓」文字（品牌标识保留在侧栏与菜单栏）。
- 容量趋势卡横轴标签恢复显示（0.18 回归修复）。

## [0.18.0-alpha] - 2026-09-07

### Added

- **面板观察增强**：面板数据区新增第三行——CPU 表面温度（proximity 传感器，按机型运行时探测，不支持时自动隐藏）与左/右风扇实时转速（策略关闭、系统自动模式下也常驻显示，便于对比「阈值触发 → 实际起转」）。面板可见时 30 秒粒度采样，关闭不采样。
- **统计页 hover 值提示**：四条曲线卡悬停显示竖游标与对应时刻数值（含电量曲线的波动带上下界）；断档区间无提示。
- **通用页**：新增「菜单栏显示电池电量图标」开关——菜单栏图标切为随实际电量填充的电池形态（充电中带闪电），可随时切回状态符号。

### Changed

- 功率流向卡头注记随数据源更新：遥测在场显示「实时遥测」，仅旧机型回退原「电池侧实测口径」注记。
- 统计四卡横轴统一为固定整点步长（24h=6h/7d=2 天/30d=7 天），消除各卡刻度不一致与末端标签截断；hover 时间标签随窗口口径。
- 风扇开关描述去除「电池温度」限定词（温度源现已可选）。
- 移除「记录自」页头徽章；数据未填满所选窗时在曲线卡内提示「数据累积中（N 天）」。

## [0.17.0-alpha] - 2026-09-07

### Added

- **适配器实时功率**：状态行与功率流改显电源适配器的实时输出功率（每 ~30 秒随负载更新，如编译 60W+ → 静息 25W；来自系统电源遥测，本机闭环实测校验），原额定功率降为副注。遥测不可用时回退额定显示。
- **风扇双温度源**：风扇智能降温新增温度源可选——电池温度（默认，行为与历史版本完全一致）/ CPU 表面温度（proximity 传感器，平滑响应负载产热；阈值独立可调 40-70°C，默认 55°C）。本机压测实证：CPU 核心瞬时温度波动达 ±14°C 不适合做阈值控制，表面传感器平滑无尖峰。传感器按机型运行时探测，不支持时诚实降级。doctor 风扇行同步显示当前源与探测结论。
- **标题栏电池图标**：主窗口标题栏可显示随电量填充的原生风格电池图标（充电中带闪电标识），通用页开关控制，默认关闭。

### Fixed

- 升级兼容：旧版本策略文件升级后风扇新配置自动落默认值，既有全部配置（充电上限/模式/风扇设置）原样保留。

## [0.16.0-alpha] - 2026-09-07

### Added

- **菜单栏电量百分比开关**：面板页脚新增「菜单栏显示电量百分比」开关（默认关）——开启后菜单栏图标旁显示当前电量（等宽数字，随轮询/采样节奏刷新，断连或旧守护进程时不显示）；偏好持久化 `app-config.json`（经共享 store 原子共写，与既有偏好字段互不覆盖），旧配置文件缺键自动兼容。

### Fixed

- **MagSafe LED 切换时通用页控件闪灰**：LED 模式切换外迁为独立轻路径——不再触发全局 busy 门，切换往返期间风扇/热保护滑杆不再整页禁用闪灰；LED 结果反馈收进组件内轻提示（成功 5 秒自动消退、失败常驻至下次 LED 操作），不再占用全局告警横幅通道（与其他控制的反馈互不覆盖）。
- **引导页守卫文案与通用页弱化语义分裂**：手工安装的守护进程健康运行时，引导页安装步与通用页（0.4.1 起）同语义——显示弱化说明（「无需安装」）+「继续」直接进入上限步；此前引导页恒显强守卫文案且无继续路径。守护进程失联/未运行时守卫原文不变（保守方向）。

### Docs

- README（中英）新增「无签名应用首次打开」指引：系统设置「仍要打开」图形路径为主，`xattr` 命令路径为备注；首页状态行更新至 0.16.0 现状综述。

## [0.15.0-alpha] - 2026-09-06

### Added

- **风格 C「仪表盘工业」Tier 2 打磨（v1.9）**：
  - 仪表内圈刻度盘：主刻度 12 + 副刻度 48，Canvas 静态绘制，仅 C 风格生效（A/B 视觉零变化）
  - 面板细线网格底纹：菜单栏弹窗 + 主窗口内容区 24pt 方格，仅 C 风格生效
  - 等宽数字扩面：仪表 hero 限充区间行、仪表板时间估算与健康卡主读出
  - 快照矩阵 258 → 270（hero 仪表 + 网格容器 2 态 12 张，三风格全列）

### Changed

- **风扇策略「抬升下限」退役（v1.9）**：v1.1 起因固件拒写风扇最低转速键（实测 result=134）而从未可配置的灰显占位策略，正式从设计移除、后续不再实现——策略 Picker 三项（恒速降温 / 两级分段 / 全速应急），线格式值 1 永久保留不复用，daemon 对其拒绝语义不变。对既有用户零行为影响（该策略此前不可选中）。本地化词条 411 → 408。

## [0.14.0-alpha] - 2026-09-06

### Added

- **MagSafe LED 控制（v1.8，stretch 池）**：接管 MagSafe 3 充电线插头指示灯——跟随系统（默认，零行为变化）/ 常灭（夜间环境）/ 常绿 / 常琥珀：
  - 通用页新增「MagSafe 指示灯」分节（Picker 即时生效；旧 daemon 升级提示；无 MagSafe 充电口机型自动隐藏）
  - daemon tick 纠偏（系统在充放切换时重写灯色，30s 心跳内恢复设定）+ 写后回读校验 + 冲突锁存（检测到 MagHue 类写入者自动停手并在 doctor/通用页提示，单写者原则）
  - 恢复红线：退出 / 停用 / 卸载一律交还系统（ACLC=0）；crash 尽力恢复（系统充放覆写自愈）
  - `doctor` 第十六项「MagSafe 指示灯」；`status` 新增 LED 行；`status --json` 携带 `magSafeLed`
  - 键位实测（ACLC ui8/1B，四值目视验证）记录于 SMC 协议文档
- **走查 UI 打磨批（5 项）**：面板页脚「退出 Cellar」→「退出」（琥珀「封存退出」→「封存」）；主窗口标题改「芯仓」；六个设置/功能页内容列宽窗下水平居中；通用页弃用 Form 重建为统一行栅格自定义分节（治标签层级参差）；统计「最大容量趋势」口径切换为标称满充容量/设计容量（与仪表板健康一致——原 MaxCapacity 键在本系统恒 100 失真）

### Changed

- 测试栈：CellarCoreCheck 476 → 507 场景（LED 模型/doctor 分支/线格式），快照 246 → 258 张（MagSafeLed 节 ×12 + FooterLinks 文案 12 张重生成），本地化 400 → 411 键

## [0.13.0-alpha] - 2026-09-06

### Added

- **原生限充协调（macOS 26.4+）**：检测系统设置中的「充电上限」（80/85/90/95/100% 五档）注册态——经实测确认原生机制为 powerd 软件策略（`ChargeCtrlPolicy`/`manualChargeLimit`，非 SMC 固件键），Cellar 对其只读、执法路径零改动：
  - 仪表板注记行「系统限充 N% 生效中」（仅手动策略口径）与冲突横幅（原生值高于 Cellar 上限时提示二选一，附「打开系统电池设置」深链）
  - **校准 / 充满一次守卫**：原生限充激活时前置拒绝（手动路径返回明确文案；调度路径静默顺延），防止校准永远到不了 100%
  - `doctor` 新增第十五项「原生限充共存」（警告 / 提示 / 失败 / 未知分级，摘要文案同步修正为十五项）；`status` 新增原生段与用户域 UI 镜像行；`status --json` daemon 段携带 `nativeLimit` 子对象
  - 兼容性：`DaemonStatus.nativeLimit` 可选字段缺席保持（旧 daemon 不上报 → App/CLI 显示升级提示）；全部控制类回包恒携带该字段（避免「旧 daemon」瞬态误判）
- 测试栈：CellarCoreCheck 438 → 476 场景（原生限充检测 23 + wire/守卫 15 + doctor 分支），快照 234 → 246 张（注记行 / 冲突横幅 × 三风格 × 双色板），本地化 387 → 400 键，覆盖率 88.95% → 89.81%

### Changed

- daemon `getStatus` 与全部控制类回包统一附加 `nativeLimit`（每请求一次只读解析 /Library 域 powerd 策略注册表，不进执法 tick）

## [0.12.0-alpha] - 2026-09-05

### Added

- **第三 UI 风格「仪表盘工业」**：外观页新增第三选项——仪表信号绿单信号色板（品牌维度单一，语义红橙保留）、等宽数字（仪表中心读数与状态行数值段等宽化）、石墨 / 浅灰仪器面板双色板；与原生 / 酒窖琥珀并存即时切换，快照回归矩阵扩至三风格（234 张）。
- 语汇沿用原生直白措辞；工业专属语汇与刻度盘仪表变体列入后续打磨。

## [0.11.0-alpha] - 2026-09-05

### Added

- **充电日程（v1.6 自动化，默认关闭）**：主窗口新增「自动化」页——按星期与时段自动切换限充上限或完全放开充电（最多 8 条，30 分钟步进，支持跨午夜窗口）。**边沿触发语义**：进窗快照当前策略、出窗恢复快照（时段内手动修改仅临时生效）；A→B 相邻窗口无缝直切；重启 / 错过边沿自动补判；关总开关立即恢复。守护进程侧日程引擎含状态落盘（原子写 + 损坏自愈）与配置三级校验（长度 / JSON / 结构值域）；配置成功后 ≤1 tick 生效。当前生效条目带「生效中」徽章，日程进入 / 恢复推送本地通知。
- **`cellar status --json`（CLI 脚本化）**：机器可读单行 JSON 输出（`daemon` 状态段键名对齐内部结构——旧 daemon 缺席的扩展字段自动省略；`route` 安装路线；`local` 本地电池读数段），退出码约定不变；默认人读输出不变。`cellar doctor` 同步新增第 14 项充电日程检查。

## [0.10.0-alpha] - 2026-09-05

### Added

- **充电热阈值可配置化（v1.5）**：通用页新增「充电热保护」节——暂停阈值（35–45 °C，步进 0.5，默认 40 °C）与滞回幅度（1–8 °C，步进 0.5，默认 3 °C）可调，滑杆松手提交、全键下发。热保护**不可关闭、无开关**：暂停点上限 45 °C 钳制（行业充电窗口上沿）+ 值域校验 + 非法配置回落默认四级 fail-safe；旧 daemon 显示升级提示。
- **恢复点派生展示**：恢复点 = 暂停点 − 滞回（默认 37 °C），只读行实时派生、不可单独调整——从配置模型上消除「恢复 ≥ 暂停」非法组合。
- **充电使能路径热守卫收编**：「充满一次」保活与校准充满相保活不再绕过热保护——高温期写停充、滞回带驻留不重写、冷却后自动恢复，满充/校准数小时遇高温强制充电的盲区消除；deadline/超时语义不变。
- **doctor 热配置检查项**：新增第 13 项「热暂停配置」，显示当前暂停点/滞回与是否默认值（明示与风扇阈值相互独立）。

## [0.9.0-alpha] - 2026-09-04

### Added

- **自动校准调度（opt-in，默认关闭）**：校准页新增调度卡——设定周期（7 / 14 / 30 / 60 / 90 天，默认 30）与夜间窗口起点（默认 01:00 起四小时窗），守护进程在窗口内自动发起电池校准；外接电源 + 空闲才启动，条件不满足顺延次日，随时可取消。
- **校准页实页化**：主窗口「校准」页上线——校准状态卡（发起 / 两步确认 / 相位进度 / 取消，与菜单栏面板同一流程）、调度卡、上次校准记录卡。
- **上次校准记录**：守护进程持久化最近一次校准的启动时间与结果（完成 / 已取消 / 超时 / 安全中止 / 重启中止），页面展示时间、结果与耗时，并提供下次自动校准时间预估。
- 发布产物新增 dmg（拖拽安装布局），与 zip 双形态并行。

## [0.8.0-alpha] - 2026-09-05

### Added

- **统计面板（主窗口侧栏）**：SQLite 周期采样（60 秒一跳常驻，35 天滚动窗口保留）+ 历史曲线页——电量曲线按充电 / 停充 / 放电三色分段并带最小-最大波动带，窖温、功耗曲线（正 = 充电输入 / 负 = 放电输出），24 小时 / 7 天 / 30 天范围切换，最大容量趋势（数据积累后显示）。采样断档（睡眠 / App 未运行）如实留空不插值；统计存储于本机用户域（`~/Library/Application Support/Cellar/stats.sqlite`），无遥测。
- **采样与界面解耦**：统计记录常驻（每分钟一跳，静息 CPU 近零），不受面板 / 主窗口可见性影响；库损坏自动重建（遥测可弃，App 不受影响）。

### Fixed

- 功率流向三角图直供边配色与标签位置修正（真实能量流动用主题强调色呈现、标签上移出线），停充态直供动态可见。

## [0.7.0-alpha] - 2026-09-04

### Added

- **实时仪表板（主窗口 + 侧栏导航）**：功率流向三角图（适配器—电池—系统三实体，流动光点动画，「只有真实流动的路径才画线」——直供边 accent 实时呈现系统能量流动）；藏酒量环（限充区间弧 + TARGET）；四指标（窖温/时间估算/电池健康/循环）；三卡片（电池规格 / 电池健康 / 适配器，未接入空态）。数据源 = AppleSmartBattery 直读 + SMC 只读键 + IOPowerSources（全公开接口，纯只读监测）；时间估算「满电还需 = 至限充上沿 / 预计可用 = 近 15 分钟斜率外推」，样本不可信显「—」不造数。
- **充电控制 / 通用 / 外观 / 关于页**：菜单栏面板与原设置窗的全部能力统一迁入主窗口侧栏（控制区滑杆语义/自动放电/风扇降温/daemon 安装管理/风格切换/诊断摘要），统计 / 校准 / 自动化占位页标注规划版本；菜单栏面板保留快捷操作形态。
- **采样多表面仲裁**：面板 / 主窗口任一可见即 1s 高频采样，全部关闭回落 60s（仪表板不成为耗电源）。

### Changed

- **设置窗退役**：设置项统一并入主窗口侧栏，菜单栏面板页脚精简为「主窗口 · 退出 Cellar」。
- **风格词汇系统扩展**：仪表板语汇按风格取词——原生主题用中性功能词（电量 / 温度 / 已停充），琥珀主题保留酒窖语汇（藏酒量 / 窖温 / 已停充 · 窖藏中）。
- **系统控件跟随主题强调色**：琥珀风格下滑杆 / 开关 / 选择器不再泄漏系统蓝（主题 tint 全树注入）。
- 界面快照矩阵 92 → 112（功率流三角图 4 态 + nodata 空态入阵）；本地化 311 → 314 key。

### Fixed

- **菜单栏图标插拔延迟**：电源事件在控制忙碌 / 通知竞态 / 节流窗口下会被静默丢弃（兜底轮询最长 60s）——事件处理改为应用无条件生效 + 丢弃路径 1.5s 自愈复查，插拔后图标 ≤2s 翻转。
- 主窗口功率流向几何缩放修正（整数除法推断陷阱致节点卡在部分窗口宽度下塌缩、文字溢出卡框——绘制改单坐标系 + 内容驱动卡宽 + 字号随容器统一缩放）。

## [0.6.1-alpha] - 2026-09-04

### Changed

- **设置窗分节视觉打磨**：通用页按「通用 / 自动放电（无节头）/ 智能风扇降温」三节分组、关于页按「版本 / 诊断」两节分组（macOS 原生 Form Section）——解决行信息紧凑、风扇区与系统项混排的观感问题；注册态与通知授权态迁入「通用」节。控件与控制逻辑零变更（纯组织结构）

## [0.6.0-alpha] - 2026-09-04

### Changed

- **面板页脚轻量化重设计**：「设置…」「退出」移至面板低角两端的纯文字轻量形态（悬停强调色反馈），替换原居中纵排的默认样式按钮；交互语义不变（设置仍先激活 App 再开窗口）。页脚组件化下沉 UI 组件库并纳入快照矩阵（界面快照 84 → 92 张，含悬停态）
- **设置窗口高度自适应**：窗口高度跟随当前页内容（原固定 560pt，短页大块留白）——三页统一滚动结构、每页独立高度槽位、测量驱动成帧（下限 260pt 短页贴身残留约 30pt）；修复 macOS TabView 窗格缓存导致的切页高度残值（重访不再跟随）

## [0.5.1-alpha] - 2026-09-04

### Fixed

- **风扇控制能力误判**：模式寄存器写后存在 ≤100ms 量级锁存延迟（真机探针实测 T+10ms 回读仍旧值、T+100ms 锁存），写后立即回读误报「写后回读不一致」→ 进入连续失败 ≥3 → 本机误判为「不支持」（实测支持机同样中招）；还原写（Md=0）同样受影响。写后回读校验改锁存重试阶梯（[100, 300, 800]ms 三次回读，任一次一致即通过；fail-visible 语义不变），仅影响 boost 进入/重写/释放等稀有转移写，不进入 tick 常规路径

## [0.5.0-alpha] - 2026-09-04

### Added

- **智能风扇降温（v1.1）**：电池温度超过阈值（默认 37 °C，独立于充电热暂停 40/37 配置）自动提速内置风扇散热；opt-in 开关默认关闭；三种转速策略（恒速降温【默认】/ 两级分段 / 全速应急）；基于真实硬件探测的运行时能力验证（不支持机型诚实显示「不支持」，不盲写）；Apple Silicon 需先切换风扇手动模式（实测验证的解锁序列）；退出/睡眠/异常一律恢复系统自动管理；设置区与面板状态行；CLI status 风扇行 + doctor 风扇检查项
- **CLI `setFan` XPC 命令与 DaemonStatus 风扇字段**（协议向后兼容）

### Fixed

- **数据目录校验兼容性缺陷**（0.4.1 引入的 root:wheel 严格判定在 macOS 惯例 admin 组环境下阻断安装——组属主不再参与判定，保留 uid 与无组/其他可写位校验；install 对既有非 root 属主目录拒绝并提示人工处置，防投毒目录被洗白）
- **设置窗口通用 Tab 内容加风扇区后固定高度裁切**（内容改滚动布局）

## [0.4.0-alpha] - 2026-09-03

### Added

- **充电侧温度暂停**：电池 ≥ 40 °C 自动暂停充电、< 37 °C 恢复（3 °C 滞回）；放电热终止后不再热态回充
- **自动放电（可选）**：电量高于上限时自动放电回到上限（默认关闭；设置 → 通用开启，双确认警示；完成/终止后 30 分钟冷却并需适配器重插才可再触发）
- **电池校准（手动）**：一键四相校准（充满至 100% → 静置平衡 2h → 放电至 10% → 恢复限充），面板内嵌四点警示确认，全程通知 + 可取消，重启即中止
- **插拔即时执法**：守护进程订阅系统电源变化事件，插/拔电 ≤1s 全量重估（插电恢复充电从最长 30s 缩到 1-2s；翻转门/温度守卫/自动放电触发同步即时化）

## [0.3.1-alpha] - 2026-09-02

Phase 3 complete — interface style system, one-shot actions (charge to full /
discharge to limit), power flow visualization, battery health, full English +
Simplified Chinese localization, snapshot test matrix, and an expanded
eleven-check `doctor`. All verified end-to-end on Apple Silicon / macOS 26
real hardware.

### Added

- **Interface style system**: Native / Cellar Amber themes with instant
  switching, dark & light adaptive; Settings window (appearance / general /
  about); menu-bar power flow visualization (adapter / floating / battery
  with measured battery-side wattage)
- **Charge to Full Once**: temporarily charge to 100% (battery calibration /
  travel), automatically resuming the charge limit afterwards
- **Discharge to Limit**: temporarily cuts adapter power and lets the battery
  drain to the charge target, then restores automatically — with hardware
  safety rails (60% floor, 40 °C cutoff, sleep abort, crash-recovery,
  residual-state patrol); requires macOS 26+ (Tahoe backend) and supported
  firmware (auto-detected, feature hidden otherwise)
- **Battery health** percentage (nominal / design capacity) in the panel
- **Power flow diagram** with real-time direction and measured wattage
- **Full English + Simplified Chinese localization** (menu bar panel,
  onboarding, settings, notifications, about)
- **doctor expanded to eleven checks**: daemon registration state (BTM),
  three-way version matrix, discharge capability & residual-state safety,
  key-generation notes, and process-level coexistence scanning; new
  `cellar doctor --devices` outputs a machine-parsable compatibility line
  (no serial numbers or hardware UUIDs)
- **Icon immediacy**: menu bar icon now reacts to plug/unplug instantly
  (system power-source notifications instead of polling)

### Changed

- Daemon protocol version bumped to `0.3.1-alpha` (capabilities discovery;
  App / daemon must be upgraded together — see README "Updating the App")
- Onboarding, notifications and panel copy available in both languages;
  daemon wire-format literals remain untranslated by design

### Fixed

- Settings window now opens in front of other apps
- Discharge confirmation moved inline (the system dialog dismissed the
  menu-bar panel)
- Power-flow arrow direction during battery discharge; floating state now
  shows a neutral "no flow" marker
- Success banners auto-dismiss after 5 seconds (previously lingered)
- Localization language matching for region-qualified preferences
  (e.g. `zh-Hans-CN`)

## [0.2.0-alpha] - 2026-09-01

Menu bar app (GUI) and embedded daemon — Phase 2 complete. Core charge
limiting remains as in 0.1.0-alpha; the App and daemon installation was
verified end-to-end on Apple Silicon / macOS 26 real hardware.

### Added

- **Menu bar app** (`App/CellarApp.xcodeproj`): battery gauge panel with
  charge arc, limit band, live limit slider, segmented status line,
  multi-state menu bar icon, and alert banner.
- **First-run onboarding** (4 steps): welcome → environment check
  (conflict gate) → daemon install authorization → set limit. Progress
  survives panel close/reopen.
- **Conflict gate**: hard block when an exact match of another
  charge-management tool is detected; soft warning requiring explicit
  confirmation for generic matches.
- **Notifications**: limit reached, write failure, and suspected external
  writer conflict (per-type 10-minute cooldown).
- **Login item**: the app starts with your account and stays in the menu
  bar.
- **Embedded root daemon via SMAppService** (`BundleProgram` string in
  `Contents/Library/LaunchDaemons/`): register/unregister through the
  system Login Items framework, with migration guidance for machines that
  have a legacy hand-installed LaunchDaemon.
- **Admin-group authorization** for mutating XPC commands — the app can
  control limits from an admin account without sudo (security impact
  documented under Changed).

### Fixed

- Menu bar icon no longer invisible in the disabled state.
- CLI status timestamp now rendered in the local timezone.
- First-install failure root cause: SMAppService plist name must include
  the `.plist` extension (registration failed with `code=108` otherwise).
- Routing detection now recognizes the SMAppService/BTM-managed job format
  in `launchctl print` output, so migration guidance is accurate.
- Install guidance now requires `/Applications`: launchd refused to spawn
  the embedded root daemon from a deep home-directory path (repeated
  spawn failures; the same binary runs fine in user mode). Moved to
  `/Applications`, the daemon runs normally.
- Onboarding gate: the first-run guide no longer flashes for
  already-registered users (load-state guard).
- App install state now reports its true state: refresh watchdog with an
  explicit "initializing" state instead of a frozen panel.

### Changed

- **Authorization model — root-only → root or admin group (gid 80)** for
  mutating XPC commands (`setLimits` / `disable` / `enable`). Security
  impact: any local admin account can now change charge limits without
  sudo; non-admin users remain rejected (rejections are rate-limited and
  the connection is cancelled after repeated failures). The daemon still
  runs as root, `getStatus` stays readable by all local users, and
  request validation is unchanged. The admin check resolves the caller's
  group list via `getpwuid_r`/`getgrouplist` (base group, never a
  hard-coded gid) so group membership cannot be spoofed.
- **Version alignment**: development builds between 0.1.0-alpha and this
  release reported `0.2.1-alpha-dev`; the release line is now unified on
  `0.2.0-alpha` (App, daemon, and CLI), with `CFBundleVersion` bumped to 2. Version comparisons are string-equality throughout, so the numeric
  step-back has no logic impact; stale daemons from dev builds surface
  via the existing stale-version prompt.
- **CI**: added an `app-build` job on `macos-26` (pinned Xcode 26.6) that
  builds the Release app bundle and uploads it as a workflow artifact. It
  is a hard gate (no `continue-on-error`) and keeps the same ad-hoc
  signing as the release artifact; the existing SPM job is unchanged.

## [0.1.0-alpha] - 2026-09-01

First runnable alpha. Core charge limiting works end-to-end on macOS 26
(verified on Apple Silicon hardware); no GUI yet.

### Added

- **Charge limiting** with configurable upper limit (60–100%) and hold band
  (hysteresis, default 2%): charges to the limit, stops, automatically
  resumes after discharge below the resume threshold.
- **Tahoe control backend** (macOS 26+): single-key `CHTE` control over the
  AppleSMC unified entry (selector 2 + data8 dispatch), hardware-verified
  stop/charge/resume cycle. Write path requires root.
- **Legacy control backend** (pre-26 systems, `CH0B`/`CH0C` dual-key with
  failure compensation) — implemented against public reference
  documentation; not yet verified on real hardware.
- **Runtime backend probe**: CHTE → CH0B detection at daemon startup;
  read-only fallback mode when no control backend is available.
- **Battery monitoring** (read-only, no root required): percent, charge/discharge,
  voltage, signed amperage, temperature, cycle count, design/raw capacities,
  per-cell voltages, FCC, adapter details (watts/voltage/current/name).
- **root LaunchDaemon** with keep-alive on crash, startup reconciliation,
  sleep policy (charging disabled before system sleep — the control key is
  a switch, not a limit, and nothing guards it during sleep), SIGTERM
  restore-to-default, and automatic recovery from transient SMC client
  failures.
- **XPC control interface** over launchd MachServices: `getStatus` /
  `setLimits` / `disable` / `enable`, root-only for mutating commands,
  request validation (type whitelist, command length cap) and per-connection
  rate limiting on rejected mutations.
- **CLI**: `cellar status` · `cellar doctor` (seven-point diagnostic report
  with exit codes for scripting) · `cellar set <limit>` ·
  `cellar enable` / `disable` · `cellar install` / `uninstall`.
- **Conflict awareness**: doctor detects other charging-management helpers
  and daemons on the machine and warns before control operations.
- **Self-verification**: 76-scenario zero-dependency verifier
  (`swift run CellarCoreCheck`) covering the decision matrix exhaustively
  (700+ boundary combinations), packet encoding, XPC message validation,
  policy persistence, and real-device smoke diagnostics.
