# The demo of the README. Render it with `demo/render.sh` (it builds the project and sets DEMO_PROJECT).
#
# The tape drives the Neovim of this machine with its real config, jdtls and mapstruct.nvim. Keys:
#   <leader>cj   fix the diagnostic at the cursor        <C-s>   save (jdtls then builds again)
# After `Escape` there is always a `Sleep`: without it the terminal reads Escape and the next key as
# one Alt key (Escape + j is <A-j>, which moves the line).
Output demo.gif

Set Shell "bash"
Set FontFamily "CaskaydiaCove Nerd Font"
Set FontSize 36
Set Width 2560
Set Height 1440
Set Padding 0
Set TypingSpeed 40ms
Set Framerate 30

# Hidden: start the editor with the cursor on the first mapper method, wait for jdtls and its
# diagnostics, start the server of mapstruct.nvim.
Hide
Type "cd $DEMO_PROJECT && clear && nvim -i NONE '+call cursor(8, 5)' src/main/java/com/acme/order/OrderMapper.java" Enter
Sleep 30s
Type ":lua require('mapstruct'); vim.cmd('MapStructServerStart')" Enter
Sleep 10s
Show

# 1. unmapped target properties: choose a fix in the menu, then save
Sleep 1500ms
Space
Type "cj"
Sleep 1500ms
Type@80ms "Ignore all"
Sleep 1200ms
Enter
Sleep 1800ms
Ctrl+S
Sleep 2s

# 2. enum constants with no target constant: the plugin adds an enum mapping method
Type "2j"
Sleep 600ms
Space
Type "cj"
Sleep 2s
Type@80ms "NEW"
Sleep 600ms
Escape
Sleep 300ms
Type `j0f"a`
Type@80ms "PAID"
Sleep 600ms
Escape
Sleep 800ms
Ctrl+S
Sleep 2s

# 3. a property type with no mapping: the plugin adds the method, you write its body
Type "3j"
Sleep 600ms
Space
Type "cj"
Sleep 2s
Type@50ms 'value.city() + ", " + value.street()'
Sleep 600ms
Escape
Sleep 800ms
Ctrl+S
Sleep 3s

Hide
Type ":qa!" Enter
Sleep 2s
