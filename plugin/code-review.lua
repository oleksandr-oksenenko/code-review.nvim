if vim.g.loaded_code_review_nvim == 1 then
  return
end
vim.g.loaded_code_review_nvim = 1

if vim.g.code_review_auto_setup == false then
  return
end

require("code-review").setup()
