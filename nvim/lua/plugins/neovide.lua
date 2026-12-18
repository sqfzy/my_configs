if not vim.g.neovide then
  return {}
end

---@type LazySpec
return {
  "AstroNvim/astrocore",
  ---@type AstroCoreOpts
  opts = {
    options = {
      g = {
        neovide_opacity = 0.85,
        neovide_hide_mouse_when_typing = true,
        neovide_fullscreen = true,
      },
    },
  },
}
