
# BotinventorySync

I’d like to share a lightweight addon that I—or, to be more honest, Gemini and I—created specifically for **WoW Forever** and **AnoCore** to make managing your alt-bots' inventory, gear, and gold much smoother and cleaner. It gives you a native Blizzard-style unified backpack and a quick party bar without cluttering your chat with whisper commands.

## Key Features

* **Party Portraits Widget:** Adds a compact, movable portrait bar for your active party bots (supports both horizontal and vertical layouts, scaling, and position locking). Simply click a bot's portrait to open or close their backpack.

* **Unified Bot Backpack:** Displays the bot's entire inventory in a single, resizable Blizzard-style window (8, 10, or 12 columns) with item quality borders, stack counts, free slot counter (with an option to exclude the 3 hidden keyring slots), and full native item tooltips.

  <img width="589" height="656" alt="image" src="https://github.com/user-attachments/assets/2b8da009-e47c-4665-b271-46a9654f5523" />

* **Equipped Bags Bar:** Displays the bot's 4 equipped bags right at the top of the window, allowing you to inspect them or unequip them via Right-Click.

  <img width="322" height="192" alt="image" src="https://github.com/user-attachments/assets/9adef82b-c3f2-4f4b-b995-a1019cf49505" />

* **Quick Item & Gold Management:**
  * **Left-Click** an item to open a trade window (`t [Item]`) or add it directly to an active trade (`give [Item]`).
  * **Shift + Left-Click** to link the item into chat.
  * **Right-Click** to open a context menu with quick actions: **Trade**, **Equip**, **Use**, **Sell**, and **Destroy**.
  
    <img width="376" height="280" alt="image" src="https://github.com/user-attachments/assets/f943c260-8397-4d96-8bb7-26239544a33c" />
    
  * **Click on Bot Gold** in the bottom-right corner to open a clean coin dialog and request a specific amount of gold, silver, and copper.
  
    <img width="725" height="222" alt="image" src="https://github.com/user-attachments/assets/01970c7b-3c9d-4a25-8b97-05b8c93c0a27" />

* **Zero Chat Spam:** Automatically hides outgoing `items` requests and long incoming inventory dumps from your chat window, while keeping regular bot whispers and system messages completely untouched.

* **Full WoW Forever Item Database & Self-Learning Cache:** Background-indexes over 24,500 Classic items for your client's locale and dynamically learns custom WoW Forever items from loot, bags, and trade windows—so icons, quality borders, and tooltips work even for items you don't own yet.

* **Multi-language UI:** Automatically adapts to English, Russian, German, Polish, French, Spanish, and Italian clients.

* **Customizable Settings & Slash Commands:** Accessible via the gear icon in the backpack window, `Esc -> Options -> AddOns -> BotinventorySync`, or `/bis` (`/bis lock`, `/bis reset`, `/bis rebuild`).

## Notes for AnoCore

* Using **Sell** from the item context menu requires the bot to currently target a vendor NPC (use the `target` bot command first).

## Installation

1. Download the latest `BotinventorySync.zip` from the [**Releases**](../../releases) page.
2. Extract the archive into your `Interface\AddOns` folder (make sure the resulting path is `Interface\AddOns\BotinventorySync`).
3. Restart the game or type `/reload`.
