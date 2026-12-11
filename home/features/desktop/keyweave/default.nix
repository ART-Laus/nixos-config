# KeyWeave — layout-aware text conversion (derivative of WKLS).
#
# The package and the Home Manager module live in the public KeyWeave flake.
# This file only enables it and configures the user's us/ru layouts: the
# upstream default maps EN <-> UA, so the transition table is switched to
# EN <-> RU while the algorithm and the layout strings stay untouched.
{ inputs, ... }:
{
  imports = [ inputs.keyweave.homeManagerModules.default ];

  programs.keyweave = {
    enable = true;
    # Insert the result into the focused field and restore the previous
    # clipboard instead of leaving the converted text there.
    paste = true;
    settings.transitions = {
      "0" = 2; # EN -> RU
      "2" = 0; # RU -> EN
    };
  };
}
