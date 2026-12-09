export interface IDataGroupData {
  [key: string]: string
}

export default interface IDataGroup {
  isNonOwnerDuplicate?: boolean;
  name: string,
  type: string,
  loadbalancer: string,
  pools: string[],
  data: IDataGroupData
}
