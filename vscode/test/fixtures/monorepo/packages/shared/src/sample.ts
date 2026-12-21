export class Greeter {
	private readonly prefix: string;

	constructor(prefix: string) {
		this.prefix = prefix;
	}

	greet(name: string): string {
		const message = `${this.prefix}, ${name}`;
		return message;
	}
}

export function add(a: number, b: number): number {
	const total = a + b;
	return total;
}

export const multiply = (a: number, b: number): number => {
	const product = a * b;
	return product;
};

export const query = `
	select ${1 + 1}
`;
