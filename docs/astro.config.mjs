// @ts-check
import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';

// https://astro.build/config
export default defineConfig({
	integrations: [
		starlight({
			title: 'terraform-proxmox-talos-cluster',
			social: [
				{ icon: 'github', label: 'GitHub', href: 'https://github.com/pascalinthecloud/terraform-proxmox-talos-cluster' },
			],
			sidebar: [
				{
					label: 'Guides',
					items: [
						{ label: 'Prepare Proxmox', slug: 'guides/provider_configuration' },
						{ label: 'Create a cluster', slug: 'guides/setup' },
						{ label: 'High availability', slug: 'guides/ha_vip' },
						{ label: 'Upgrade Talos and Kubernetes', slug: 'guides/upgrade_talos' },
						{ label: 'Change, replace and remove nodes', slug: 'guides/operations' },
						{ label: 'Security', slug: 'guides/security' },
						{ label: 'Observability', slug: 'guides/observability' },
						{ label: 'Migrate from v1 to v2', slug: 'guides/migrate_v2' },
					],
				},
				{
					label: 'Reference',
					items: [
						{ label: 'Inputs and outputs', link: 'https://github.com/pascalinthecloud/terraform-proxmox-talos-cluster#required-inputs' },
					],
				},
			],
		}),
	],
});
