# What RedM servers are missing

Checked 29 December 2026.

## Method

I pulled the 2,100 newest topics in the Cfx.re RedM Releases category (1 March to 29 December 2026) and matched titles against the operations features a server needs. Titles miss things, so every zero was followed by a forum full-text search and a web search. "Not found" below means those three searches found nothing. It doesn't prove nobody has built one privately.

## Results

| Need | What exists | Verdict |
| --- | --- | --- |
| Restore a character's lost items, weapons or money | No release title mentions rollback or snapshots. Web results were Minecraft, Hytale and ARK plugins. | Built: `rs_rollback` |
| Accessibility for deaf, low vision or colour-blind players | No release title mentions accessibility, captions, subtitles or colour blindness. | Built: `rs_access` |
| Seeing hitches, entity counts and network ids | Entity trackers exist (MrGold's Entities Security). No release title covers hitches or network ids. | Built: `rs_pulse` |
| Anticheat, bans, player screening | M-ServerGuard is free for VORP and RSG, though escrowed. | Skipped |
| Combat logging | BS-CombatLog is free and open source. Fixitfy's Combat Log System is free. | Skipped |
| Admin menus and tickets | 51 matching titles, 11 of them not marked paid. | Skipped |
| Scheduled restart warnings | txAdmin broadcasts `scheduledRestart` events already. | Skipped |

Combat logging had zero title matches in the 2026 crawl and would have been a false gap. The follow-up search found both scripts, which are older than the crawl window.

## Why these three matter

An open Cfx.re issue reports RedM horses and other entities going invisible or desynced once network ids pass 8000, at about 260 players and only around 3,000 networked entities (FivemCopilot22, 2026). Nobody has confirmed a cause or fix. `rs_pulse` records the highest network id and warns at 7500, so an owner can tell whether a bad night matches that report. It can't fix the engine.

A review of Red Dead Redemption 2 by a deaf-gaming site says only some dialogue is subtitled, and that hunting and approaching enemies rely on sounds with no visual cue (Can I Play That?, 2019). RedM servers add player voice chat on top.

## References

BScriptDevelopment. (2025, October 6). *BS-CombatLog [Free] [OpenSource]* [Online forum post]. Cfx.re. https://forum.cfx.re/t/5357417

Can I Play That?. (2019, February 19). *Deaf game review – Red Dead Redemption 2*. https://caniplaythat.com/2019/02/19/deaf-game-review-red-dead-redemption-2/

Cfx.re. (n.d.). *RedM releases* [Forum category]. Retrieved December 29, 2026, from https://forum.cfx.re/c/redm-releases/60

Cfx.re. (n.d.). *Server events*. Retrieved December 29, 2026, from https://docs.fivem.net/docs/scripting-reference/events/server-events/

FivemCopilot22. (2026, May 7). *NetID > 8000 causing entity/horse desync with, despite only ~3k networked entities* (Issue #3968) [GitHub issue]. https://github.com/citizenfx/fivem/issues/3968

Fixitfy. (2025, October 5). *Combat Log System* [Online forum post]. Cfx.re. https://forum.cfx.re/t/5357142

MrGoldDev. (2026, April 4). *Entities Security: RedM* [Online forum post]. Cfx.re. https://forum.cfx.re/t/5395233

MundisEmporium. (2026, June 5). *M-ServerGuard: RedM anticheat, server security & moderation* [Online forum post]. Cfx.re. https://forum.cfx.re/t/5407683

Rexshack-RedM. (n.d.). *rsg-core* (Version 3.8.2) [Computer software]. GitHub. https://github.com/Rexshack-RedM/rsg-core

txAdmin. (n.d.). *Custom events* [Documentation]. GitHub. https://github.com/citizenfx/txAdmin/blob/master/docs/events.md

VORPCORE. (n.d.). *vorp_core* and *vorp_inventory* [Computer software]. GitHub. https://github.com/VORPCORE

VORPCORE. (2026). *VORP_txAdmin* [Computer software]. GitHub. https://github.com/VORPCORE/VORP_txAdmin

VORPCORE. (2026). *vorp_inventory-v2* [Computer software]. GitHub. https://github.com/VORPCORE/vorp_inventory-v2
