local M = {}

function M.tableLength(T)
    local count = 0
    for _ in pairs(T) do count = count + 1 end
    return count
end

function M.startswith(text, prefix)
    return text:find(prefix, 1, true) == 1
end

function M.getLastKey(T)
  local lastKey = nil
  for k, v in pairs(T) do lastKey = k end
  return lastKey
end

return M
