// The sibling projects that the header menu and the home page list. The sites of all of
// them use this file: the project at a site's own address is the current one. A project
// marked `soon` gets no link until its site is live. The logos are under
// docgen/theme/assets/projects.
export interface Project {
    name: string;
    href?: string;
    blurb: string;
    logo: string;
    soon?: boolean;
}

export interface ProjectItem extends Project {
    current: boolean;
    logoSrc: string;
}

export const projects: Project[] = [
    { name: 'Scribe', href: 'https://scribe.ericplane.dev/', blurb: 'Player data, without the plumbing', logo: 'scribe.svg' },
    { name: 'Limner', href: 'https://limner.ericplane.dev/', blurb: 'Interfaces, painted where they change', logo: 'limner.svg', soon: true },
    { name: 'Signet', href: 'https://signet.ericplane.dev/', blurb: 'Networking, sealed and typed', logo: 'signet.svg', soon: true },
    { name: 'Steward', blurb: 'Game management for Roblox creators', logo: 'steward.svg', soon: true },
];

export function projectItems(site: URL | undefined, base: string): ProjectItem[] {
    return projects.map((project) => {
        const current = project.href !== undefined && site !== undefined && new URL(project.href).origin === site.origin;
        return {
            ...project,
            current,
            href: current ? base : project.soon ? undefined : project.href,
            logoSrc: `${base}assets/projects/${project.logo}`,
        };
    });
}
