export default interface IIrule{
  isNonOwnerDuplicate?: boolean;
  datagroups: string[],
  loadbalancer: string,
  name: string,
  virtualservers: string[],
  pools: string[],
  definition: string,
}
