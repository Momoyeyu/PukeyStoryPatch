-- 立绘 / UI 贴图 / 动态材质运行时替换规则表（无需虚幻引擎烘焙）
-- 使用方法：
-- 1. 在游戏内按 F8（或控制台输入 pf_dump）导出 ue4ss/PukeySnapshot.txt 查看 Image 控件名或材质名
-- 2. 将下方规则的 enabled 设为 true，并填写目标关键字 pattern 与本地 .png/.jpg 绝对路径
return {
    {
        enabled = false,
        type = "image",
        pattern = "Portrait",
        file = "C:/Path/To/Your/custom_portrait.png",
        matchSize = false,
    },
    {
        enabled = false,
        type = "material",
        pattern = "M_Fam",
        param = "BaseColor",
        file = "C:/Path/To/Your/custom_texture.png",
    },
}
