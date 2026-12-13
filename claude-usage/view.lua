-- Lookups in the session view that session.view returns.

local M = {}

-- Every block of `window`, in all its layers.
function M.blocks(window)
  local out = {}
  for _, layer in ipairs(window.layers or {}) do
    for _, b in ipairs(layer.blocks or {}) do
      table.insert(out, b)
    end
  end
  return out
end

-- The window holding `block_id`.
function M.window_of(view, block_id)
  for _, w in ipairs(view.windows or {}) do
    for _, b in ipairs(M.blocks(w)) do
      if b.block_id == block_id then return w end
    end
  end
  return nil
end

-- The layout of the window's tiled layer: a node with either `block_id` or a
-- `split` holding `before` and `after` nodes.
function M.tiled_layout(window)
  for _, layer in ipairs(window.layers or {}) do
    if layer.kind == "tiled" then return layer.layout end
  end
  return nil
end

return M
