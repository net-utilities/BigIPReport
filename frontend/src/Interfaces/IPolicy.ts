export default interface IPolicy {
  isNonOwnerDuplicate?: boolean;
    definition: string,
    loadbalancer: string,
    name: string,
    virtualservers: string[],
}
