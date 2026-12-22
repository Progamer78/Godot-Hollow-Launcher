#include "ExecutableCore.inc"
#include <fstream>
#include <iostream>
int main(int argc,char **argv) {
    if(argc<2) return 2;
    std::ifstream file(argv[1],std::ios::binary|std::ios::ate);
    if(!file || file.tellg()<0) return 2;
    uint64_t total=uint64_t(file.tellg()), needed=total;
    if(needed>128ULL*1024*1024) {
        std::vector<uint8_t> header(65536,0);
        file.seekg(0); file.read(reinterpret_cast<char*>(header.data()),header.size());
        header.resize(size_t(file.gcount()));
        if(!PlayerExecutable::stub_size(header.data(),header.size(),total,needed)) { std::cout<<"unsupported\n"; return 1; }
    }
    std::vector<uint8_t> b(static_cast<size_t>(needed), 0); file.seekg(0);
    file.read(reinterpret_cast<char*>(b.data()),b.size());
    if(uint64_t(file.gcount())!=needed) return 2;
    std::vector<std::array<uint8_t,32>> keys; std::string error;
    if(!PlayerExecutable::candidates(b,keys,error)) { std::cout<<"unsupported\n"; return 1; }
    bool match=false;
    if(argc>2) {
        size_t at=std::stoull(argv[2]);
        if(at<=b.size() && b.size()-at>=32) for(auto &key:keys) if(std::memcmp(key.data(),b.data()+at,32)==0) match=true;
    }
    std::cout<<"candidates="<<keys.size()<<" expected_location_matches="<<match<<"\n";
    return argc>2 && !match ? 3:0;
}
