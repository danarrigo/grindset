export type Service = {
  name: string;
  color: string;
  /** False when there is no logo, so the tile shows the first letter like the app does. */
  logo?: false;
  darkLogo?: true;
};

const black = "#18191b";

export const youtube: Service = { name: "YouTube", color: "#ff0033" };

/** The app's Social media category, in the app's order. */
export const socialServices: readonly Service[] = [
  { name: "Instagram", color: "radial-gradient(120% 120% at 25% 105%, #fdcb5c 0 12%, #f4683c 38%, #d62f7f 62%, #8a3ac8 88%)" },
  { name: "TikTok", color: black },
  { name: "Reddit", color: "#ff4500" },
  { name: "X", color: black },
  { name: "Facebook", color: "#0866ff" },
  { name: "Snapchat", color: "#f7e600", darkLogo: true },
  { name: "LinkedIn", color: "#0a66c2" },
  { name: "Pinterest", color: "#e60023" },
  { name: "Threads", color: black },
  { name: "Bluesky", color: "#1185fe" },
  { name: "Tumblr", color: "#2c3f57" },
  { name: "Quora", color: "#b92b27" },
  { name: "VK", color: "#0077ff" },
  { name: "Weibo", color: "#e6162d" },
  { name: "9GAG", color: black },
  { name: "BeReal", color: black },
  { name: "Lemon8", color: "#f5e400", logo: false, darkLogo: true },
  { name: "Likee", color: "#7a4dff", logo: false },
  { name: "Kwai", color: "#ff5a1f" },
  { name: "Mastodon", color: "#6364ff" },
  { name: "Imgur", color: "#1bb76e" },
];

export const logoHref = (service: Service) => `/logos/services.svg#${service.name.toLowerCase()}`;
