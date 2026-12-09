BotinventorySync_ItemIDs = {}

-- Все ID классического WoW (1..24500) + кастомные предметы WoW Forever будут доучиваться в кэш автоматически
for id = 1, 24500 do
    BotinventorySync_ItemIDs[#BotinventorySync_ItemIDs + 1] = id
end

