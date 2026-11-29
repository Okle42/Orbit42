#!/bin/sh
# README 截圖（衛星網頁面板）用的假衛星畫面：專案、網址、內容全是示範，印完停著等截圖
# 用法：sh docs/images/demo-term-web.sh <預覽網址>
U="${1:-http://127.0.0.1:5173/}"
B='\033[1m'; D='\033[2m'; G='\033[32m'; X='\033[0m'
printf "${B}✻ Claude Code${X}  ${D}~/projects/demo-site${X}\n\n"
printf "${B}> 價目表在手機上會擠在一起，修好後開預覽給我看${X}\n\n"
printf "● ${B}Update${X}(src/pages/Pricing.css)\n  ${D}⎿  Updated with 4 additions and 2 removals${X}\n\n"
printf "● ${B}Bash${X}(npm run dev)\n  ${D}⎿  Local: %s${X}\n\n" "$U"
printf "● 已在這顆衛星上方打開預覽：\n"
printf "  三欄價目表，手機寬度會自動改成直排。\n\n"
printf "${D}────────────────────────────────────────────────────────${X}\n"
printf "> "
sleep 120
