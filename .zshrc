# Enable Powerlevel10k instant prompt. Should stay close to the top of ~/.zshrc.
# Initialization code that may require console input (password prompts, [y/n]
# confirmations, etc.) must go above this block; everything else may go below.
if [[ -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh" ]]; then
  source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh"
fi

# The repo folder, found through the ~/.zshrc link.
export DOTFILES="${${(%):-%x}:A:h}"

typeset -U path PATH
if [[ $OSTYPE == darwin* ]]; then
  [[ -x /opt/homebrew/bin/brew ]] && eval "$(/opt/homebrew/bin/brew shellenv)"
  BOB_NVIM_BIN="$HOME/Library/Application Support/bob/nvim-bin"
else
  BOB_NVIM_BIN="${XDG_DATA_HOME:-$HOME/.local/share}/bob/nvim-bin"
fi
path=("$BOB_NVIM_BIN" "$HOME/.local/bin" "$HOME/.cargo/bin" "$HOME/.dotnet/tools" "$HOME/go/bin" "$HOME/.opencode/bin" $path)
[[ -d "$HOME/Android/Sdk" ]] && export ANDROID_HOME="$HOME/Android/Sdk" && path+=("$ANDROID_HOME/platform-tools")

if (( $+commands[nvim] )); then
  alias vim='nvim'
  export EDITOR='nvim'
elif (( $+commands[vim] )); then
  export EDITOR='vim'
else
  export EDITOR='nano'
fi
export VISUAL="$EDITOR"

[[ -f /etc/profile.d/apps-bin-path.sh ]] && emulate sh -c '. /etc/profile.d/apps-bin-path.sh'
[[ -f ~/.profile ]] && emulate sh -c '. ~/.profile'

(( $+commands[mise] )) && eval "$(mise activate zsh)"

export LESS_TERMCAP_mb=$'\e[1;32m'
export LESS_TERMCAP_md=$'\e[1;32m'
export LESS_TERMCAP_me=$'\e[0m'
export LESS_TERMCAP_se=$'\e[0m'
export LESS_TERMCAP_so=$'\e[01;33m'
export LESS_TERMCAP_ue=$'\e[0m'
export LESS_TERMCAP_us=$'\e[1;4;31m'

# Path to your oh-my-zsh installation.
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="powerlevel10k/powerlevel10k"
plugins=(git zsh-syntax-highlighting zsh-autosuggestions kubectl history sudo web-search copypath copyfile copybuffer dirhistory jsontools)
[[ -r $ZSH/oh-my-zsh.sh ]] && source $ZSH/oh-my-zsh.sh

# To customize prompt, run `p10k configure` or edit ~/.p10k.zsh.
[[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh

# On Plasma, ~/.config/environment.d sets this; other sessions use the same socket when it exists.
if [[ -z $SSH_AUTH_SOCK && -S "$XDG_RUNTIME_DIR/ssh-agent.socket" ]]; then
  export SSH_AUTH_SOCK="$XDG_RUNTIME_DIR/ssh-agent.socket"
fi

(( $+commands[zoxide] )) && eval "$(zoxide init zsh)"
# ng completion script starts Node, so its output is kept until ng changes.
if (( $+commands[ng] )); then
  _ng_completion="${XDG_CACHE_HOME:-$HOME/.cache}/zsh/ng-completion.zsh"
  if [[ ! -s $_ng_completion || $commands[ng] -nt $_ng_completion ]]; then
    mkdir -p ${_ng_completion:h} && ng completion script >| $_ng_completion
  fi
  source $_ng_completion
  unset _ng_completion
fi

source "$DOTFILES/zsh/functions.zsh"

# ls with icons and colours (lsd), folders first
alias ll='ls -alF'
alias la='ls -A'
alias l='ls -CF'
alias LS='lsd'
alias LST='lsd --tree --depth 2'
alias LL='lsd -la --git'
alias LA='lsd -A'
alias LAT='lsd -A --tree --depth 2'
alias lf='du -hs -- *(DN) | sort -h'
alias top='htop'

alias open-projects='cd ~/Documents/Projects'
alias open-dot='cd "$DOTFILES"'
alias rebash='source ~/.zshrc'
alias openbash='vim ~/.bashrc'
alias openprofile='vim ~/.profile'
alias opennpm='vim ~/.npmrc'
alias openhosts='sudoedit /etc/hosts'
alias openzsh='vim ~/.zshrc'
alias openvim='vim ~/.vimrc'
alias openneovim='vim ~/.config/nvim/init.lua'
alias erase-node-modules-and-dist='clean-build-dirs'

if [[ $OSTYPE == darwin* ]]; then
  alias openhere='open .'
else
  alias xopen='xdg-open'
  alias openhere='xdg-open . &> /dev/null'
  alias openenvironment='sudoedit /etc/environment'
  alias alert='notify-send --urgency=low -i "$([ $? = 0 ] && echo terminal || echo error)" "$(fc -ln -1 | sed -e '\''s/[;&|][[:space:]]*alert$//'\'')"'
  unalias update-mirrors update-mirrors-eos 2>/dev/null
  function update-mirrors { install-ranked-mirrors /etc/pacman.d/mirrorlist arch --max-delay 43200 }
  alias eos-mirrors='eos-rankmirrors --sort rate --timeout 15'
  function update-mirrors-eos { install-ranked-mirrors /etc/pacman.d/endeavouros-mirrorlist endeavouros }
  alias update-all-mirrors='update-mirrors && update-mirrors-eos && paru -Syyu'
  alias update-keyring='sudo pacman -Sy archlinux-keyring endeavouros-keyring && sudo pacman -Su'
fi
