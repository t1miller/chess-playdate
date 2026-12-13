import "CoreLibs/keyboard"

-- TextInput: the system keyboard, with a length limit and an optional
-- transform (e.g. string.upper). The keyboard doesn't show what's typed:
-- the screen behind it draws playdate.keyboard.text (onChange says when).

local keyboard <const> = playdate.keyboard

TextInput = {}

---@param initial string
---@param maxLength integer
---@param transform (fun(text: string): string)?
---@param onDone fun(text: string) the player pressed OK (not called on cancel)
---@param onChange fun()? the text changed, or the keyboard moved
---@param onHide fun()? the keyboard has closed (OK or cancel), after onDone
function TextInput.show(initial, maxLength, transform, onDone, onChange, onHide)
    keyboard.textChangedCallback = function()
        local text = keyboard.text
        if transform then text = transform(text) end
        if #text > maxLength then text = text:sub(1, maxLength) end
        if text ~= keyboard.text then keyboard.text = text end
        if onChange then onChange() end
    end
    keyboard.keyboardAnimatingCallback = onChange or function() end
    keyboard.keyboardWillHideCallback = function(ok)
        keyboard.textChangedCallback = nil
        keyboard.keyboardWillHideCallback = nil
        -- Wait for the SDK to pop its input handler before onDone can
        -- open a dialog (e.g. Lichess time controls) with a new handler.
        local text = keyboard.text
        keyboard.keyboardDidHideCallback = function()
            keyboard.keyboardDidHideCallback = nil
            keyboard.keyboardAnimatingCallback = nil
            if ok then onDone(text) end
            if onHide then onHide() end
        end
    end
    keyboard.show(initial)
end
