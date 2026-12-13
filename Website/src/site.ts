/** Facts shared by every page; change them here, not in page text. */
export const site = {
  name: 'RouteFM',
  developer: 'Redsoft',
  company: 'Redsoft Software And Consultancy Ltd',
  github: 'https://github.com/3mincan/routefm',
  buyMeACoffee: 'https://buymeacoffee.com/3mincan',
  supportEmail: 'support@routefm.com',
  /** The Mac app comes from our Homebrew tap; the DMG is the same file, attached to the tap's releases.
   *  Homebrew 7 loads casks from other taps only once they are trusted, hence `brew trust` first. */
  brewInstall: 'brew trust --cask 3mincan/routefm/routefm && brew install --cask 3mincan/routefm/routefm',
  macDownload: 'https://github.com/3mincan/homebrew-routefm/releases/latest/download/RouteFM.dmg',
  /** No country in the link: Apple opens the visitor's own store. */
  appStore: 'https://apps.apple.com/app/routefm/id6821637710',
  tagline: 'The keyboard-first, dual-pane file manager for Mac and iPhone — with an AI that plans, and you who decide.',
};
