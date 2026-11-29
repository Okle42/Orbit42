#!/bin/sh
# README 截圖（衛星裡的 3D 面板）用的假衛星畫面：專案、檔名全是示範，印完停著等截圖
B='\033[1m'; D='\033[2m'; G='\033[32m'; X='\033[0m'
printf "${B}✻ Claude Code${X}  ${D}~/projects/demo-models${X}\n\n"
printf "${B}> 做一顆帶環的行星模型，環要斜一點，做好直接打開給我看${X}\n\n"
printf "● ${B}Write${X}(make_planet.py)\n  ${D}⎿  Wrote 38 lines${X}\n\n"
printf "● ${B}Bash${X}(python3 make_planet.py ringed_planet.obj)\n  ${D}⎿  ringed_planet.obj · 13,824 面${X}\n\n"
printf "● ${B}Bash${X}(orbit3d ringed_planet.obj)\n  ${D}⎿  已開在這顆衛星上方${X}\n\n"
printf "● 做好了：球體半徑 1、兩圈環傾斜 30°，上方可以切等角／前／右／上、線框。\n\n"
printf "${D}────────────────────────────────────────────────────────${X}\n"
printf "> "
sleep 120
