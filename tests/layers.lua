local bags = ContainerFrameCombinedBags
local buttons = { TradeCatBagFoldButton, TradeCatBagSortButton, TradeCatBagItemsButton, TradeCatBagLayoutButton }
assert(#buttons == 4)

-- Verify who actually draws each icon. Matching the frame level of an
-- unrelated UIParent button is not a substitute for drawing in the bag.
local faces = {}
local brush, holdIcon, arrow
for _, button in ipairs(buttons) do
  local name, face = button:GetName(), button.fullAnchor
  assert(button:GetParent() == UIParent and button.kind == 'Button', name .. ': added to the controller grid')
  assert(face and face.kind == 'Frame' and face:GetParent() == bags, name .. ': not drawn in the bags')
  assert(face.mouse == false and not faces[face], name .. ': not a separate, passive visual')
  faces[face] = true
  local textures = 0
  for _, child in ipairs(objects) do
    assert(child:GetParent() ~= button, name .. ': artwork left on the outside button')
    if child:GetParent() == face then
      assert(child.kind ~= 'Button', name .. ': nested controller target')
      if child.kind == 'texture' then
        textures = textures + 1
        if child:GetAtlas() == 'bag-arrow' then arrow = child end
        if button == TradeCatBagSortButton and child.fullAnchor == face then brush = child end
      elseif child.template == 'InputIconTextureFrameTemplate' then
        holdIcon = child
      end
    end
  end
  assert(textures >= 2, name .. ': missing artwork')
end
assert(arrow and arrow:GetParent() == TradeCatBagFoldButton.fullAnchor)
assert(holdIcon and holdIcon:GetParent() == TradeCatBagSortButton.fullAnchor)
print('PASS: icons, arrow and R3 ring belong to bags, not to controller targets')

local function checkHeader()
  for _, button in ipairs(buttons) do
    local face = button.fullAnchor
    assert(button:IsShown() and face:IsShown() and face.anchor[2] == bags, button:GetName())
    assert(face:GetFrameStrata() == bags:GetFrameStrata() and face:GetFrameLevel() > bags:GetFrameLevel())
    assert(button:GetFrameStrata() == face:GetFrameStrata() and button:GetFrameLevel() == face:GetFrameLevel())
    assert(math.abs(button:GetEffectiveScale() - face:GetEffectiveScale()) < 0.0005)
  end
end

NS.UpdateBagColumn()
NS.RefreshBagHeader()
checkHeader()
UIParent:SetScale(0.8)
for _, layer in ipairs({{'MEDIUM', 110, 0.75}, {'MEDIUM', 8, 1.25}, {'HIGH', 30, 1}}) do
  bags:SetFrameStrata(layer[1])
  bags:SetFrameLevel(layer[2])
  bags:SetScale(layer[3])
  for _, button in ipairs(buttons) do
    button:GetScript('OnUpdate')(button, 0.016)
  end
  checkHeader()
end
print('PASS: input follows the artwork when bags are raised, lowered or scaled')

local sort = TradeCatBagSortButton
for _, case in ipairs({{'NORMAL','up'}, {'PUSHED','down'}, {'NORMAL','up'}}) do
  sort:SetButtonState(case[1])
  sort:GetScript('OnUpdate')(sort, 0.016)
  assert(brush:GetAtlas() == 'bags-button-autosort-' .. case[2])
end
print('PASS: hold and release redraw the native sort artwork')

NS.db.bagSortButton, NS.db.bagItemsButton = false, false
NS.RefreshBagHeader()
assert(not sort.fullAnchor:IsShown() and not TradeCatBagItemsButton.fullAnchor:IsShown())
assert(TradeCatBagLayoutButton.fullAnchor:IsShown() and TradeCatBagFoldButton.fullAnchor:IsShown())
NS.db.bagSortButton, NS.db.bagItemsButton = true, true
NS.RefreshBagHeader()
checkHeader()
bags:Hide()
for _, button in ipairs(buttons) do assert(not button:IsShown() and not button.fullAnchor:IsShown()) end
bags:Show()
checkHeader()
print('PASS: settings, closing and reopening keep the buttons and their artwork together')
SlashCmdList.TRADECAT('layer')
