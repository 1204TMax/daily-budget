# 每日预算（Dime 个人版）

基于开源记账 App [Dime](https://github.com/rafsoh/dimeApp) 修改的个人试用版，沿用 GPL-3.0：把每天能花的钱按收入自动分好。功能、预算规则和验证入口见 [PERSONAL_BUDGET.md](PERSONAL_BUDGET.md)。下文保留上游项目介绍，所附 App Store 链接属于原版 Dime，并非本仓库的下载地址。

## 不连服务器能用什么

- 单机就能用：记账、分类、费用分析、CSV 导入导出、「新建账单」快捷指令动作。全新安装从第一次打开的当天起算，生活费默认是 0，记一笔收入后按规则分账，不会继承别人的历史而出现负数。
- 需要工作台服务器：收益日报同步、走服务器的截图识别、整本账单备份。服务器地址填在 `app/dime/Models/HubConfiguration.swift`，用不到就不管它。
- 截图识别可以直连：在 App「设置 → 截图识别」里填自己的 DeepSeek API key，识别请求由手机直接发给 DeepSeek，不经过任何服务器。key 只存在本机钥匙串，不进仓库；识别费用算在填 key 的人自己的 DeepSeek 账户上。

## 两个配置文件

- `app/dime/Models/HubConfiguration.swift`：工作台服务器地址。
- `app/dime/Models/BudgetConfiguration.swift`：预算规则的金额和日期——首页起算日、三个规则生效日、固定开销每天预留多少、默认月目标。日期留空（`nil`）表示从第一次打开当天起算、最新规则对每天都生效；预留额填 `0` 就是不预留。

## 构建与安装

1. 用 Xcode 打开 `app/dime.xcodeproj`，Scheme 选 `dime`。
2. 在 Signing & Capabilities 里选自己的 Team，并把 Bundle ID 改成自己独有的再装到手机。
3. 依赖包由 Xcode 自动解析。模型逻辑不开 Xcode 也能测，命令见 [PERSONAL_BUDGET.md](PERSONAL_BUDGET.md) 的「构建与验证入口」。

## 快捷指令：截图识别并记账

App 向「快捷指令」App 提供两个动作：「新建账单」不联网；「识别收支截图并记账」要先在设置里填 DeepSeek key（或连接工作台）。

搭「截图记账」只有三步。在 iPhone 的「快捷指令」App 里新建一个快捷指令，依次添加：

1. 「截屏」
2. 本 App 的「识别收支截图并记账」，「收支截图」选上一步的截图
3. 「显示通知」，内容选上一步返回的结果

再到「设置 → 操作按钮 → 快捷指令」选中它，付款后长按操作按钮即可。App 里也有这份说明：「设置 → 截图识别」拉到底，点「快捷指令怎么搭：三步说明」。

### 给 agent 的操作说明

如果你是替机主操作 iPhone 的 agent，按下面做。界面文字以机主手机上实际显示的为准，找不到对应项就停下来问机主，不要猜。

1. 先确认识别可用：打开本 App 的「设置 → 截图识别」，确认已填 DeepSeek key，或已连接工作台。两者都没有时，识别动作不会记账。
2. 打开「快捷指令」App，点右上角「+」新建快捷指令。
3. 点「添加操作」，搜索「截屏」，选中系统的截屏动作。
4. 再点「添加操作」，在搜索结果的「App」一栏找到本 App，选「识别收支截图并记账」。点它的截图参数，选上一步「截屏」的输出。
5. 再添加「显示通知」，把通知内容设为「识别收支截图并记账」返回的结果文字。
6. 给快捷指令命名（例如「截图记账」）并保存。
7. 需要绑操作按钮的话：打开「设置 → 操作按钮 → 快捷指令」，选中刚建的快捷指令。
8. 验收：截一张付款截图，运行快捷指令，通知里应出现记账结果；再打开 App 确认这笔已经入账。

<p align="center">
  <img src="./docs/assets/hero.png" width="451" style="max-width: 100%; height: auto;" />
</p>

Dime is a 100% free, open-source personal finance tracker built with iOS design guidelines in mind. [Download Dime on the App Store.](https://apps.apple.com/sg/app/dime-budget-expense-tracker/id1635280255)

## App Preview

<p align="center">
  <img src="./docs/assets/3.png" height="300" /> 
  <img src="./docs/assets/4.png" height="300" /> 
  <img src="./docs/assets/5.png" height="300" />
  <img src="./docs/assets/6.png" height="300" />
</p>
<p align="center">
  <img src="./docs/assets/7.png" height="300" />
  <img src="./docs/assets/8.png" height="300" />
  <img src="./docs/assets/9.png" height="300" />
</p>

## Why You’ll Love Dime

- 100% free forever, with no paywall or ads.
- Beautifully iOS-centric design, with simplicity at its core.
- Insightful expenditure breakdowns over various time periods.
- Create budgets based on expense categories and stick to them.
- Create recurring expenses with custom time frames.
- Sync your expenses, categories and budgets with other devices via iCloud.
- Custom reminders to input your expenses.
- Biometric authentication to protect your data.
- Home screen quick actions make capturing new expenses a breeze.
- A gorgeous night theme for dark mode fanatics.
- Informative home and lock screen widgets keep you updated at a glance.

## How to help

- Please feel free to raise [issues](https://github.com/rarfell/dimeApp/issues) for any inquiries, suggestions for improvements, or bugs you encounter.
- You're welcome to fork the repository and propose changes through a pull request, although the decision to merge it rests with the project maintainers.
- To follow along with app updates, follow [@budgetwithdime](https://x.com/budgetwithdime) on X / Twitter
- If you would like to discuss with the contributors, feel free to drop [Rafael](https://x.com/rarfell) or [Jeffrey](https://x.com/jefcodes) a DM!

## How to build

### Required

- Xcode

### Build Steps

- Clone this project either via Xcode or terminal:
  `git clone https://github.com/rarfell/dimeApp.git`
- For branch selection use:
  `--single-branch --branch [branchname]` after `clone`
- After completion, open `dime.xcodeproj` using Xcode.
- Please let all dependecies update automatically but we would recommend to run
  `File > Packages > Resolve Package Versions` to ensure, everything is updated.

## Third party dependencies

- [Alamofire](https://github.com/Alamofire/Alamofire)
- [CloudKitSyncMonitor](https://github.com/ggruen/CloudKitSyncMonitor)
- [ConfettiSwiftUI](https://github.com/simibac/ConfettiSwiftUI)
- [CrookedText](https://github.com/duemunk/CrookedText)
- [SwiftUI Introspect](https://github.com/siteline/swiftui-introspect)
- [IsScrolling](https://github.com/fatbobman/IsScrolling)
- [Popovers](https://github.com/aheze/Popovers/)
- ScrollViewStyle
- STools

## Licence

This project is licensed under the GNU General Public License v3.0 - see the [LICENSE](LICENSE) file for details.
