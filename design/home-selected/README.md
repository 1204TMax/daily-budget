# 首页选定方案

用户选定「生活主卡」：昨日收入进入产品明细，生活为最大的横向卡，存款、固定开销、今日省下三卡并列。保留真实原生金额和原有记账入口，不把整张效果图当页面。

参考图与生成物料清单统一保存在任务 outputs/selected-home-20261105/asset-manifest.json；选定原图为 outputs/home-income-flow-20261105/首页方案-生活主卡.png。5张独立素材位于 app/dime/Assets.xcassets/Home，罐子为透明PNG。生成提示词保存在上述任务目录 asset-prompts.json，三只带空白玻璃底座的新版罐子见 fidelity/asset-prompts.json，原始生成图保留未删除。

金额、日期和缺报规则见 PERSONAL_BUDGET.md，验收记录见任务 outputs/selected-home-20261105/verification.json。不在此重复公式。

真机对照保留满屏山丘、生活主卡、三张并列分账卡与底栏。每张分账卡的两项数据固定左右并排并覆盖玻璃底座，金额按明确列宽显示，不改成上下行、不截断为省略号。实际截图通过 CUA 的 iPhone 镜像取得并在对话内检查；独立 PNG 导出未成功，不把生成效果图当真机截图。
