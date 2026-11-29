#!/bin/sh
# README 截圖用的假衛星畫面：印一段像 Claude Code 的對話（專案、檔名、內容全是示範），印完停著等截圖
B='\033[1m'; D='\033[2m'; G='\033[32m'; R='\033[31m'; C='\033[36m'; X='\033[0m'
printf "${B}✻ Claude Code${X}  ${D}~/projects/demo-shop${X}\n\n"
printf "${B}> 購物車改數量後總價沒更新，幫我修好並補測試${X}\n\n"
printf "● 我先看購物車的元件和計算總價的地方。\n\n"
printf "● ${B}Read${X}(src/cart/CartItem.tsx)\n  ${D}⎿  Read 96 lines${X}\n\n"
printf "● ${B}Read${X}(src/cart/useCartTotal.ts)\n  ${D}⎿  Read 41 lines${X}\n\n"
printf "● 找到了：改數量時只更新了畫面上的數字，沒有重新計算總價。\n\n"
printf "● ${B}Update${X}(src/cart/useCartTotal.ts)\n  ${D}⎿  Updated with 2 additions and 1 removal${X}\n"
printf "     ${R}- }, [items.length]);${X}\n"
printf "     ${G}+ }, [items]);${X}\n"
printf "     ${G}+ // 數量或單價變了都要重算${X}\n\n"
printf "● ${B}Bash${X}(npm test -- cart)\n  ${D}⎿${X}  ${G}PASS${X}  tests/cart.test.ts ${D}(6 tests)${X}\n\n"
printf "● 修好了：改數量、刪商品、套折扣碼，總價都會即時更新；\n"
printf "  新增 2 個測試，全部通過。\n\n"
printf "${D}────────────────────────────────────────────────────────${X}\n"
printf "> "
sleep 120
